import AVFoundation
import Foundation
import Opus

/// Opus inside an MP4: the sample table, and the conversion to something the
/// system will play.
///
/// `MP4Probe` reads one box to name the codec. This reads the whole table —
/// `stsc`, `stsz`, `stco` — because those three boxes are the file: they say
/// where every packet starts and how long it is. Decoding them in order gives
/// PCM, and PCM written into a CAF is a file `AVAudioFile` accepts. The
/// conversion happens once per file and is cached, because a five-minute track
/// is a few seconds of work and nobody should pay it twice.
enum OpusMP4 {
    // MARK: - The sample table

    struct TrackInfo: Equatable {
        let packetOffsets: [Int]
        let packetSizes: [Int]
        let channels: Int
        let preSkip: Int

        var packetCount: Int { packetOffsets.count }
    }

    /// Reads the sample table. Returns nil for anything that is not Opus in an
    /// MP4, so callers can keep their ordinary failure path.
    static func read(contentsOf url: URL) -> TrackInfo? {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        return parse(data)
    }

    static func parse(_ data: Data) -> TrackInfo? {
        let top = children(data, from: 0, to: data.count)
        guard let moov = top.first(where: { $0.type == "moov" }) else { return nil }

        for trak in children(data, from: moov.contentStart, to: moov.end) where trak.type == "trak" {
            guard let info = parseTrack(data, trak: trak) else { continue }
            return info
        }
        return nil
    }

    private static func parseTrack(_ data: Data, trak: MP4Box) -> TrackInfo? {
        guard let mdia = children(data, from: trak.contentStart, to: trak.end).first(where: { $0.type == "mdia" }),
              let minf = children(data, from: mdia.contentStart, to: mdia.end).first(where: { $0.type == "minf" }),
              let stbl = children(data, from: minf.contentStart, to: minf.end).first(where: { $0.type == "stbl" })
        else { return nil }

        let boxes = children(data, from: stbl.contentStart, to: stbl.end)
        guard let stsd = boxes.first(where: { $0.type == "stsd" }),
              let stsz = boxes.first(where: { $0.type == "stsz" }),
              let stsc = boxes.first(where: { $0.type == "stsc" }),
              let chunkBox = boxes.first(where: { $0.type == "stco" || $0.type == "co64" })
        else { return nil }

        guard let configuration = opusConfiguration(data, stsd: stsd) else { return nil }
        guard let sizes = sampleSizes(data, stsz: stsz), !sizes.isEmpty else { return nil }
        guard let chunks = chunkOffsets(data, box: chunkBox, is64: chunkBox.type == "co64"), !chunks.isEmpty else { return nil }
        let chunkRuns = chunkTable(data, stsc: stsc)

        var offsets: [Int] = []
        offsets.reserveCapacity(sizes.count)
        var sample = 0

        for (index, chunkStart) in chunks.enumerated() {
            let perChunk = samplesPerChunk(chunkRuns, chunk: index + 1)
            var offset = chunkStart
            var taken = 0
            while taken < perChunk, sample < sizes.count {
                offsets.append(offset)
                offset += sizes[sample]
                sample += 1
                taken += 1
            }
            if sample >= sizes.count { break }
        }

        guard !offsets.isEmpty else { return nil }
        return TrackInfo(
            packetOffsets: offsets,
            packetSizes: Array(sizes.prefix(offsets.count)),
            channels: configuration.channels,
            preSkip: configuration.preSkip
        )
    }

    private struct Configuration {
        let channels: Int
        let preSkip: Int
    }

    /// The `dOps` box inside the `Opus` sample entry: channel count and the
    /// number of samples to throw away at the start.
    private static func opusConfiguration(_ data: Data, stsd: MP4Box) -> Configuration? {
        // version/flags (4) + entry count (4), then the entries.
        let entries = children(data, from: stsd.contentStart + 8, to: stsd.end)
        guard let entry = entries.first(where: { $0.type == "Opus" }) else { return nil }

        // An audio sample entry carries 28 bytes of fixed fields — reserved,
        // data reference, version/revision/vendor, channels, sample size,
        // compression id, packet size, sample rate — before any child boxes.
        // Scanning from the start reads those zeros as a zero-length box.
        var offset = entry.contentStart + 28
        while offset + 8 <= entry.end {
            let type = fourCC(data, offset + 4)
            if type == "dOps" {
                let payload = offset + 8
                guard payload + 10 <= entry.end else { return nil }
                let channels = Int(data[data.startIndex + payload + 1])
                let preSkip = Int(be16(data, payload + 2))
                return Configuration(channels: max(1, channels), preSkip: preSkip)
            }
            let size = Int(be32(data, offset))
            guard size >= 8 else { return nil }
            offset += size
        }
        // No dOps: stereo is the overwhelmingly common case and a wrong guess
        // still decodes, it just puts the channels in the wrong places.
        return Configuration(channels: 2, preSkip: 0)
    }

    private static func sampleSizes(_ data: Data, stsz: MP4Box) -> [Int]? {
        let base = stsz.contentStart
        guard base + 12 <= stsz.end else { return nil }
        let constantSize = Int(be32(data, base + 4))
        let count = Int(be32(data, base + 8))
        guard count > 0, count < 50_000_000 else { return nil }

        if constantSize > 0 {
            return [Int](repeating: constantSize, count: count)
        }
        guard base + 12 + count * 4 <= stsz.end else { return nil }
        var sizes = [Int](repeating: 0, count: count)
        for index in 0..<count {
            sizes[index] = Int(be32(data, base + 12 + index * 4))
        }
        return sizes
    }

    private static func chunkOffsets(_ data: Data, box: MP4Box, is64: Bool) -> [Int]? {
        let base = box.contentStart
        guard base + 8 <= box.end else { return nil }
        let count = Int(be32(data, base + 4))
        guard count > 0, count < 50_000_000 else { return nil }
        let width = is64 ? 8 : 4
        guard base + 8 + count * width <= box.end else { return nil }

        var offsets = [Int](repeating: 0, count: count)
        for index in 0..<count {
            offsets[index] = is64
                ? Int(be64(data, base + 8 + index * 8))
                : Int(be32(data, base + 8 + index * 4))
        }
        return offsets
    }

    private struct ChunkRun {
        let firstChunk: Int
        let samplesPerChunk: Int
    }

    private static func chunkTable(_ data: Data, stsc: MP4Box) -> [ChunkRun] {
        let base = stsc.contentStart
        guard base + 8 <= stsc.end else { return [] }
        let count = Int(be32(data, base + 4))
        guard count > 0, count < 1_000_000, base + 8 + count * 12 <= stsc.end else { return [] }

        var runs: [ChunkRun] = []
        runs.reserveCapacity(count)
        for index in 0..<count {
            let entry = base + 8 + index * 12
            runs.append(ChunkRun(
                firstChunk: Int(be32(data, entry)),
                samplesPerChunk: Int(be32(data, entry + 4))
            ))
        }
        return runs
    }

    private static func samplesPerChunk(_ runs: [ChunkRun], chunk: Int) -> Int {
        var result = runs.first?.samplesPerChunk ?? 0
        for run in runs where run.firstChunk <= chunk {
            result = run.samplesPerChunk
        }
        return result
    }

    // MARK: - Conversion

    /// Where the converted file for a given original lives. Stable across
    /// launches: path, size and modification date, hashed.
    static func convertedURL(for url: URL) -> URL {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = values?.fileSize ?? 0
        let modified = Int(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in "\(url.path)|\(size)|\(modified)".utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3
        }
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Converted", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(String(hash, radix: 16)).caf")
    }

    /// A file the system can play for this track: the conversion if it exists,
    /// the original otherwise.
    static func playableURL(for url: URL) -> URL {
        let converted = convertedURL(for: url)
        return FileManager.default.fileExists(atPath: converted.path) ? converted : url
    }

    /// Decodes the whole file to 48 kHz float PCM in a CAF. Slow enough to be
    /// worth caching, fast enough to be worth waiting for once.
    @discardableResult
    static func convert(url: URL) throws -> URL {
        let destination = convertedURL(for: url)
        if FileManager.default.fileExists(atPath: destination.path) { return destination }

        guard let data = try? Data(contentsOf: url, options: .alwaysMapped),
              let track = parse(data),
              let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: AVAudioChannelCount(track.channels)),
              let decoder = OpusDecoder(sampleRate: 48_000, channels: track.channels)
        else {
            throw Failure.notOpus
        }

        let temporary = destination.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: temporary)
        let file = try AVAudioFile(forWriting: temporary, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

        var pending = preSkipPadding(track.preSkip, channels: track.channels)
        var written: AVAudioFramePosition = 0

        for index in 0..<track.packetCount {
            let start = track.packetOffsets[index]
            let size = track.packetSizes[index]
            guard size > 0, start >= 0, start + size <= data.count else { continue }
            let packet = data.subdata(in: (data.startIndex + start)..<(data.startIndex + start + size))
            guard let decoded = try? decoder.decode(packet: packet), !decoded.isEmpty else { continue }

            var samples = decoded
            if !pending.isEmpty {
                let drop = min(pending.count, samples.count)
                samples.removeFirst(drop)
                pending.removeFirst(drop)
            }
            if !samples.isEmpty {
                written += try write(samples, to: file, format: format, channels: track.channels)
            }
        }

        try FileManager.default.moveItem(at: temporary, to: destination)
        Trace.mark("opus.converted \(Int(written / 48_000))s")
        return destination
    }

    enum Failure: Error {
        /// The file is not Opus in an MP4, or the decoder refused to start.
        case notOpus
    }

    /// The encoder's look-ahead is stored in the file and must not be played.
    private static func preSkipPadding(_ samples: Int, channels: Int) -> [Float] {
        [Float](repeating: 0, count: max(0, samples) * channels)
    }

    private static func write(
        _ interleaved: [Float],
        to file: AVAudioFile,
        format: AVAudioFormat,
        channels: Int
    ) throws -> AVAudioFramePosition {
        let frames = interleaved.count / channels
        guard frames > 0 else { return 0 }
        // Written in chunks: a 10-minute file is 28 million samples and does not
        // belong in one allocation.
        var offset = 0
        var total: AVAudioFramePosition = 0
        let chunk = 48_000

        while offset < frames {
            let count = min(chunk, frames - offset)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { break }
            buffer.frameLength = AVAudioFrameCount(count)
            guard let output = buffer.floatChannelData else { break }
            for channel in 0..<channels {
                for frame in 0..<count {
                    output[channel][frame] = interleaved[(offset + frame) * channels + channel]
                }
            }
            try file.write(from: buffer)
            total += AVAudioFramePosition(count)
            offset += count
        }
        return total
    }

    // MARK: - Boxes

    struct MP4Box {
        let type: String
        let start: Int
        /// First byte after the box header — the payload.
        let contentStart: Int
        let end: Int
    }

    static func children(_ data: Data, from start: Int, to end: Int) -> [MP4Box] {
        var boxes: [MP4Box] = []
        var offset = start
        while offset + 8 <= end {
            let size = Int(be32(data, offset))
            let type = fourCC(data, offset + 4)

            if size == 1 {
                guard offset + 16 <= end else { break }
                let large = Int(be64(data, offset + 8))
                guard large >= 16, offset + large <= end else { break }
                boxes.append(MP4Box(type: type, start: offset, contentStart: offset + 16, end: offset + large))
                offset += large
                continue
            }
            if size == 0 {
                boxes.append(MP4Box(type: type, start: offset, contentStart: offset + 8, end: end))
                break
            }
            guard size >= 8, offset + size <= end else { break }
            boxes.append(MP4Box(type: type, start: offset, contentStart: offset + 8, end: offset + size))
            offset += size
        }
        return boxes
    }

    static func be16(_ data: Data, _ offset: Int) -> UInt16 {
        guard offset + 2 <= data.count else { return 0 }
        let base = data.startIndex + offset
        return (UInt16(data[base]) << 8) | UInt16(data[base + 1])
    }

    static func be32(_ data: Data, _ offset: Int) -> UInt32 {
        guard offset + 4 <= data.count else { return 0 }
        let base = data.startIndex + offset
        return (UInt32(data[base]) << 24) | (UInt32(data[base + 1]) << 16)
            | (UInt32(data[base + 2]) << 8) | UInt32(data[base + 3])
    }

    static func be64(_ data: Data, _ offset: Int) -> UInt64 {
        (UInt64(be32(data, offset)) << 32) | UInt64(be32(data, offset + 4))
    }

    static func fourCC(_ data: Data, _ offset: Int) -> String {
        guard offset + 4 <= data.count else { return "" }
        let base = data.startIndex + offset
        return String(data[base..<(base + 4)].map { Character(UnicodeScalar($0)) })
    }
}
