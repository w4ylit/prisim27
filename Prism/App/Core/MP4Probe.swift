import Foundation

/// Reads the codec out of an MP4/M4A container without decoding it.
///
/// `AVAudioFile` says only "the operation could not be completed", which is
/// true and useless. The container always names its codec, and a `.m4a` is just
/// an MP4: `opus`, `fLaC`, `ac-3` and FairPlay-protected audio can all live in
/// one, and AVFoundation can open none of them. Crest solves this by decoding
/// through FFmpeg; until Prism does, it can at least say precisely what it found
/// instead of failing quietly.
enum MP4Probe {
    struct Info: Equatable {
        let brands: [String]
        let codecs: [String]
        let fragmented: Bool
        let drm: Bool

        /// A sentence a person can act on, or nil when the file looks ordinary.
        var explanation: String? {
            if drm {
                return "This file is protected (FairPlay). Apple Music downloads cannot be played by another app."
            }
            if codecs.contains(where: { $0.caseInsensitiveCompare("Opus") == .orderedSame }) {
                return "Opus audio inside an .m4a. iOS has no Opus decoder, so AVFoundation refuses it — Prism decodes it to PCM once, then plays that."
            }
            if codecs.contains("fLaC") {
                return "FLAC inside an .m4a. AVFoundation reads FLAC as .flac or .caf, not in an MP4 container."
            }
            if codecs.contains("ac-3") || codecs.contains("ec-3") {
                return "Dolby Digital audio. The iPhone decodes it for video, not for music files — convert to AAC or FLAC."
            }
            if codecs.contains("alac"), codecs.count == 1 {
                return "ALAC inside an .m4a. This should play; if it does not the file is probably damaged."
            }
            if fragmented {
                return "A fragmented MP4. These are made for streaming, and AVAudioFile often cannot open them — remux to a normal .m4a."
            }
            return nil
        }

        var codecLabel: String {
            guard !codecs.isEmpty else { return "unknown" }
            return codecs.joined(separator: "/")
        }
    }

    static func read(contentsOf url: URL) -> Info? {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), data.count > 16 else { return nil }
        return parse(data)
    }

    static func parse(_ data: Data) -> Info? {
        let top = boxes(in: data, from: 0, to: data.count)
        guard !top.isEmpty else { return nil }

        var brands: [String] = []
        var codecs: [String] = []
        var fragmented = false
        var drm = false

        for box in top {
            switch box.type {
            case "ftyp":
                brands = brandStrings(data, box: box)
            case "moov":
                let moov = Array(data[box.start..<box.end])
                drm = containsFourCC(moov, "sinf")
                codecs.append(contentsOf: codecFourCCs(in: data, box: box))
                fragmented = containsFourCC(moov, "mvex")
            default:
                break
            }
        }
        guard !brands.isEmpty || !codecs.isEmpty else { return nil }
        return Info(brands: brands, codecs: uniq(codecs), fragmented: fragmented, drm: drm)
    }

    // MARK: - Box walking

    private struct Box {
        let type: String
        let start: Int
        let end: Int
    }

    private static func boxes(in data: Data, from start: Int, to end: Int) -> [Box] {
        var result: [Box] = []
        var offset = start
        while offset + 8 <= end {
            let size = Int(be32(data, offset))
            var type = fourCC(data, offset + 4)
            var header = 8
            if size == 1 {
                // 64-bit size follows the type.
                guard offset + 16 <= end else { break }
                let large = be64(data, offset + 8)
                guard large > 16 else { break }
                header = 16
                result.append(Box(type: type, start: offset, end: min(end, offset + Int(large))))
                offset += Int(large)
                continue
            }
            if size == 0 {
                // Extends to the end of the enclosing box.
                result.append(Box(type: type, start: offset, end: end))
                break
            }
            guard size >= 8, offset + size <= end else { break }
            if type.isEmpty { type = "????" }
            result.append(Box(type: type, start: offset, end: offset + size))
            offset += size
            _ = header
        }
        return result
    }

    /// moov → trak → mdia → minf → stbl → stsd → sample entries.
    private static func codecFourCCs(in data: Data, box: Box) -> [String] {
        var found: [String] = []
        for trak in boxes(in: data, from: box.start + 8, to: box.end) where trak.type == "trak" {
            for mdia in boxes(in: data, from: trak.start + 8, to: trak.end) where mdia.type == "mdia" {
                for minf in boxes(in: data, from: mdia.start + 8, to: mdia.end) where minf.type == "minf" {
                    for stbl in boxes(in: data, from: minf.start + 8, to: minf.end) where stbl.type == "stbl" {
                        for stsd in boxes(in: data, from: stbl.start + 8, to: stbl.end) where stsd.type == "stsd" {
                            // 8 header + 4 version/flags + 4 entry count
                            let entries = boxes(in: data, from: stsd.start + 16, to: stsd.end)
                            for entry in entries where entry.type != "????" {
                                found.append(entry.type)
                            }
                        }
                    }
                }
            }
        }
        return found
    }

    private static func brandStrings(_ data: Data, box: Box) -> [String] {
        var brands: [String] = []
        var offset = box.start + 8
        if offset + 4 <= box.end {
            brands.append(fourCC(data, offset))
            offset += 4
        }
        offset += 4  // minor version
        while offset + 4 <= box.end {
            brands.append(fourCC(data, offset))
            offset += 4
        }
        return brands.filter { $0 != "\\0\\0\\0\\0" && !$0.isEmpty }
    }

    // MARK: - Bits

    private static func be32(_ data: Data, _ offset: Int) -> UInt32 {
        guard offset + 4 <= data.count else { return 0 }
        let base = data.startIndex + offset
        return (UInt32(data[base]) << 24) | (UInt32(data[base + 1]) << 16)
            | (UInt32(data[base + 2]) << 8) | UInt32(data[base + 3])
    }

    private static func be64(_ data: Data, _ offset: Int) -> UInt64 {
        (UInt64(be32(data, offset)) << 32) | UInt64(be32(data, offset + 4))
    }

    private static func fourCC(_ data: Data, _ offset: Int) -> String {
        guard offset + 4 <= data.count else { return "" }
        let base = data.startIndex + offset
        let bytes = data[base..<(base + 4)].map { Character(UnicodeScalar($0)) }
        return String(bytes).trimmingCharacters(in: .whitespaces)
    }

    private static func containsFourCC(_ bytes: [UInt8], _ fourcc: String) -> Bool {
        let needle = Array(fourcc.utf8)
        guard needle.count == 4, bytes.count >= 4 else { return false }
        for index in 0...(bytes.count - 4) where bytes[index] == needle[0] {
            if bytes[index + 1] == needle[1], bytes[index + 2] == needle[2], bytes[index + 3] == needle[3] {
                return true
            }
        }
        return false
    }

    private static func uniq(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }
}
