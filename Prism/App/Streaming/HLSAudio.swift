import Foundation

/// Audio from YouTube's HLS playlist, for a song the plain audio offers cannot play.
///
/// Some player answers carry no plain `audio/mp4` URL but do name an HLS playlist
/// (`streamingData.hlsManifestUrl`). The playlist's segments are MPEG transport stream, with
/// AAC audio in them. This takes the audio out of those segments and writes it as an ADTS AAC
/// file, which AVAudioFile opens like any other file the player plays.
///
/// Deliberate limits:
/// - A master playlist is answered with its audio-only variant when it has one, otherwise the
///   lowest-bandwidth variant, whose audio is the one we keep.
/// - Only transport-stream segments with AAC (stream type 0x0F) are read. A fragmented MP4
///   segment, or an encrypted playlist, is refused with a reason, not guessed at.
/// - The whole song is downloaded before it plays, the same as the other audio routes.
enum HLSAudio {
    enum Failure: LocalizedError {
        case manifest(String)
        case notTransportStream
        case noAudioStream
        case empty

        var errorDescription: String? {
            switch self {
            case .manifest(let why): return "HLS playlist: \(why)"
            case .notTransportStream: return "HLS segments are not transport stream"
            case .noAudioStream: return "HLS segments have no AAC audio"
            case .empty: return "HLS playlist had no audio"
            }
        }
    }

    /// Downloads the playlist's audio and writes it to `destination` as ADTS AAC.
    static func download(manifest: URL, userAgent: String, to destination: URL) async throws {
        let text = try await fetchText(manifest, userAgent: userAgent)
        let media = try await mediaURLs(from: text, base: manifest, userAgent: userAgent)
        guard !media.isEmpty else { throw Failure.manifest("no segments") }
        Trace.mark("hls segments \(media.count)")

        var transport = Data()
        for segment in media.prefix(2_000) {
            let chunk = try await fetchData(segment, userAgent: userAgent)
            transport.append(chunk)
        }
        let aac = try audioFromTransportStream(transport)
        guard !aac.isEmpty else { throw Failure.empty }
        try aac.write(to: destination, options: .atomic)
        Trace.mark("hls audio \(aac.count / 1024) KB")
    }

    // MARK: - Playlists

    /// The media segments to fetch. A master playlist is first narrowed to one variant.
    static func mediaURLs(from text: String, base: URL, userAgent: String) async throws -> [URL] {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.first == "#EXTM3U" else { throw Failure.manifest("not a playlist") }

        if lines.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }) {
            guard let variant = chooseVariant(lines: lines, base: base) else {
                throw Failure.manifest("no variant")
            }
            let next = try await fetchText(variant, userAgent: userAgent)
            return try await mediaURLs(from: next, base: variant, userAgent: userAgent)
        }

        if lines.contains(where: { $0.hasPrefix("#EXT-X-KEY") && !$0.contains("METHOD=NONE") }) {
            throw Failure.manifest("encrypted")
        }
        return lines.compactMap { line -> URL? in
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
            return URL(string: line, relativeTo: base)?.absoluteURL
        }
    }

    /// The audio-only variant when there is one, otherwise the lowest bandwidth.
    private static func chooseVariant(lines: [String], base: URL) -> URL? {
        var variants: [(bandwidth: Int, audioOnly: Bool, url: URL)] = []
        var pending: (bandwidth: Int, audioOnly: Bool)?
        for line in lines {
            if line.hasPrefix("#EXT-X-STREAM-INF") {
                let bandwidth = firstInt(after: "BANDWIDTH=", in: line) ?? Int.max
                // The codecs are named on this line, so the variant is audio-only when only AAC is named.
                let audioOnly = line.contains("mp4a") && !line.contains("avc1")
                pending = (bandwidth, audioOnly)
            } else if !line.isEmpty, !line.hasPrefix("#"), let mark = pending {
                if let url = URL(string: line, relativeTo: base)?.absoluteURL {
                    variants.append((mark.bandwidth, mark.audioOnly, url))
                }
                pending = nil
            }
        }
        if let audio = variants.filter({ $0.audioOnly }).min(by: { $0.bandwidth < $1.bandwidth }) {
            return audio.url
        }
        return variants.min(by: { $0.bandwidth < $1.bandwidth })?.url
    }

    private static func firstInt(after key: String, in line: String) -> Int? {
        guard let range = line.range(of: key) else { return nil }
        let digits = line[range.upperBound...].prefix { $0.isNumber }
        return Int(digits)
    }

    // MARK: - Transport stream

    /// The AAC audio of a transport stream, as one ADTS stream. The PES headers are stripped, and
    /// the payload of every packet on the audio PID is kept in order.
    static func audioFromTransportStream(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        let packet = 188
        guard bytes.count >= packet, bytes[0] == 0x47 else { throw Failure.notTransportStream }

        // Programme table: the PMT's PID, from the first programme that is not the network table.
        var pmtPID: Int?
        for start in stride(from: 0, to: bytes.count - packet + 1, by: packet) where pid(bytes, start) == 0 {
            guard let body = payload(bytes, start), body.count > 1 + Int(body[0]) + 8 else { continue }
            var index = 1 + Int(body[0]) + 8
            while index + 4 <= body.count - 4 {
                let program = Int(body[index]) << 8 | Int(body[index + 1])
                let entry = (Int(body[index + 2] & 0x1F) << 8) | Int(body[index + 3])
                if program != 0 { pmtPID = entry; break }
                index += 4
            }
            if pmtPID != nil { break }
        }
        guard let pmt = pmtPID else { throw Failure.noAudioStream }

        // Stream table: the first AAC (ADTS) audio stream.
        var audioPID: Int?
        for start in stride(from: 0, to: bytes.count - packet + 1, by: packet) where pid(bytes, start) == pmt {
            guard let body = payload(bytes, start), body.count > 1 + Int(body[0]) + 12 else { continue }
            var index = 1 + Int(body[0]) + 8 + 4
            let infoLength = Int(body[index - 2] & 0x0F) << 8 | Int(body[index - 1])
            index += infoLength
            while index + 5 <= body.count - 4 {
                let type = body[index]
                let elementary = (Int(body[index + 1] & 0x1F) << 8) | Int(body[index + 2])
                let length = (Int(body[index + 3] & 0x0F) << 8) | Int(body[index + 4])
                if type == 0x0F { audioPID = elementary; break }
                index += 5 + length
            }
            if audioPID != nil { break }
        }
        guard let audio = audioPID else { throw Failure.noAudioStream }

        // The audio itself: each PES packet's elementary data, header stripped.
        var out = Data()
        out.reserveCapacity(data.count / 8)
        for start in stride(from: 0, to: bytes.count - packet + 1, by: packet) where pid(bytes, start) == audio {
            guard let body = payload(bytes, start) else { continue }
            var from = 0
            if bytes[start + 1] & 0x40 != 0 {
                // A new PES packet: 00 00 01, stream id, length (2), flags (2), header length (1).
                guard body.count >= 9, body[0] == 0, body[1] == 0, body[2] == 1 else { continue }
                from = 9 + Int(body[8])
            }
            if from < body.count { out.append(contentsOf: body[from...]) }
        }
        return out
    }

    private static func pid(_ bytes: [UInt8], _ start: Int) -> Int {
        (Int(bytes[start + 1] & 0x1F) << 8) | Int(bytes[start + 2])
    }

    /// The payload bytes of one transport packet, or nil when it has none.
    private static func payload(_ bytes: [UInt8], _ start: Int) -> [UInt8]? {
        let control = (bytes[start + 3] >> 4) & 0x03
        guard control & 0x01 != 0 else { return nil }
        var offset = 4
        if control & 0x02 != 0 {
            offset += 1 + Int(bytes[start + 4])
        }
        guard offset < 188 else { return nil }
        return Array(bytes[(start + offset)..<(start + 188)])
    }

    // MARK: - Network

    private static func fetchText(_ url: URL, userAgent: String) async throws -> String {
        let data = try await fetchData(url, userAgent: userAgent)
        guard let text = String(data: data, encoding: .utf8) else { throw Failure.manifest("unreadable") }
        return text
    }

    private static func fetchData(_ url: URL, userAgent: String) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard status == 200 else { throw Failure.manifest("HTTP \(status)") }
        return data
    }
}
