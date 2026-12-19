import Foundation

/// FLAC tags, read from the file itself.
///
/// AVFoundation decodes FLAC but does not surface its Vorbis comments, so a FLAC
/// library showed filenames instead of titles, no artist, no album and no
/// cover. The blocks are trivial to walk: 4 bytes of header per block, and both
/// the tags and the exact sample rate / bit depth / length live in there.
///
/// Pure `Data` in, values out — no AVFoundation, so it is unit-testable.
enum FlacTags {
    struct Picture {
        let data: Data
        let width: Int
        let height: Int
    }

    struct Info {
        var title: String?
        var artist: String?
        var album: String?
        var trackNumber: Int?
        var year: String?
        var sampleRate: Double?
        var bitDepth: Int?
        var channels: Int?
        var duration: TimeInterval?
        var picture: Picture?
        /// ReplayGain, in dB, as the tags state it. Crest, foobar2000 and most
        /// rippers write these; they are the honest way to even out loudness.
        var replayGainTrack: Double?
        var replayGainAlbum: Double?
        var replayGainTrackPeak: Double?
    }

    /// Reads only the metadata blocks, stopping at the first audio frame, so
    /// this is a few kilobytes of I/O for a 50 MB file.
    static func read(contentsOf url: URL) -> Info? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        // The marker plus the biggest tag block we are willing to read.
        guard let head = try? handle.read(upToCount: 4 + 4 * 1024 * 1024), !head.isEmpty else { return nil }
        return parse(head)
    }

    static func parse(_ data: Data) -> Info? {
        let bytes = [UInt8](data)
        guard bytes.count > 8, bytes[0] == 0x66, bytes[1] == 0x4C, bytes[2] == 0x61, bytes[3] == 0x43 else {
            return nil // "fLaC"
        }

        var info = Info()
        var offset = 4
        var isLast = false

        while !isLast, offset + 4 <= bytes.count {
            let header = bytes[offset]
            isLast = (header & 0x80) != 0
            let type = header & 0x7F
            let length = Int(bytes[offset + 1]) << 16 | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
            let start = offset + 4
            guard length >= 0, start + length <= bytes.count else { break }
            let block = Array(bytes[start..<(start + length)])

            switch type {
            case 0: parseStreamInfo(block, into: &info)
            case 4: parseVorbisComment(block, into: &info)
            case 6: parsePicture(block, into: &info)
            default: break
            }

            offset = start + length
        }

        // A FLAC with no tags at all is still a usable track, so only report
        // failure when nothing whatsoever was found.
        let hasAnything = info.title != nil || info.duration != nil || info.picture != nil
        return hasAnything ? info : nil
    }

    /// STREAMINFO: 16 bits min block, 16 max block, 24 min frame, 24 max frame,
    /// then 20 bits sample rate, 3 channels-1, 5 bits (depth-1), 36 total samples.
    private static func parseStreamInfo(_ block: [UInt8], into info: inout Info) {
        guard block.count >= 18 else { return }
        let sampleRate = Double(Int(block[10]) << 12 | Int(block[11]) << 4 | Int(block[12]) >> 4)
        let channels = Int((block[12] >> 1) & 0x07) + 1
        let depth = Int(((block[12] & 0x01) << 4) | (block[13] >> 4)) + 1
        // 36 bits: the low nibble of byte 13, then bytes 14...17. The high
        // nibble of byte 13 is the tail of the bit depth, and must not be
        // allowed into the sample count (it inflated duration by 50,000×).
        var totalSamples = Int(block[13] & 0x0F) << 32
        for index in 14..<18 {
            totalSamples = totalSamples << 8 | Int(block[index])
        }

        if sampleRate > 0 { info.sampleRate = sampleRate }
        info.channels = channels
        if depth > 0 { info.bitDepth = depth }
        if sampleRate > 0, totalSamples > 0 {
            info.duration = Double(totalSamples) / sampleRate
        }
    }

    /// VORBIS_COMMENT: all lengths are little-endian, then `KEY=value` UTF-8.
    private static func parseVorbisComment(_ block: [UInt8], into info: inout Info) {
        var index = 0
        func readUInt32() -> Int? {
            guard index + 4 <= block.count else { return nil }
            let value = Int(block[index]) | Int(block[index + 1]) << 8 | Int(block[index + 2]) << 16 | Int(block[index + 3]) << 24
            index += 4
            return value
        }

        guard let vendorLength = readUInt32(), vendorLength >= 0, index + vendorLength <= block.count else { return }
        _ = vendorLength
        index += vendorLength
        guard let count = readUInt32(), count >= 0 else { return }

        for _ in 0..<count {
            guard let length = readUInt32(), length >= 0, index + length <= block.count else { return }
            let raw = block[index..<(index + length)]
            index += length
            guard let entry = String(bytes: raw, encoding: .utf8),
                  let separator = entry.firstIndex(of: "=") else { continue }
            let key = entry[..<separator].uppercased()
            let value = String(entry[entry.index(after: separator)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }

            switch key {
            case "TITLE": info.title = info.title ?? value
            case "ARTIST": info.artist = info.artist ?? value
            case "ALBUM": info.album = info.album ?? value
            case "TRACKNUMBER", "TRACK": info.trackNumber = info.trackNumber ?? Int(value.split(separator: "/").first ?? "")
            case "DATE", "YEAR": info.year = info.year ?? value
            case "REPLAYGAIN_TRACK_GAIN":
                info.replayGainTrack = parseGain(value)
            case "REPLAYGAIN_ALBUM_GAIN":
                info.replayGainAlbum = parseGain(value)
            case "REPLAYGAIN_TRACK_PEAK":
                info.replayGainTrackPeak = Double(value)
            default: break
            }
        }
    }

    /// "+3.21 dB" or "-7.5 dB" — sometimes without the unit.
    static func parseGain(_ text: String) -> Double? {
        let cleaned = text.replacingOccurrences(of: "dB", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespaces)
        return Double(cleaned)
    }

    /// PICTURE: type, mime, description, then the image. Type 3 is the front
    /// cover; if the file has no front cover, the first picture is kept.
    private static func parsePicture(_ block: [UInt8], into info: inout Info) {
        var index = 0
        func readUInt32() -> Int? {
            guard index + 4 <= block.count else { return nil }
            let value = Int(block[index]) << 24 | Int(block[index + 1]) << 16 | Int(block[index + 2]) << 8 | Int(block[index + 3])
            index += 4
            return value
        }
        func skip(_ count: Int) -> Bool {
            guard count >= 0, index + count <= block.count else { return false }
            index += count
            return true
        }

        guard let pictureType = readUInt32(),
              let mimeLength = readUInt32(), skip(mimeLength),
              let descriptionLength = readUInt32(), skip(descriptionLength),
              let width = readUInt32(), let height = readUInt32(),
              skip(8), // depth, colours
              let dataLength = readUInt32(), dataLength >= 0,
              index + dataLength <= block.count
        else { return }

        // Front cover wins; otherwise the first picture is better than none.
        if info.picture != nil, pictureType != 3 { return }
        let imageBytes = Data(block[index..<(index + dataLength)])
        guard !imageBytes.isEmpty else { return }
        info.picture = Picture(data: imageBytes, width: width, height: height)
    }
}
