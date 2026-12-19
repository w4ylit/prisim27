import CommonCrypto
import Foundation

/// JioSaavn: a catalogue that hands out a playable CDN URL with no cipher, no
/// token and no account — which is exactly why it is the first streaming source
/// here. The YouTube path needs signature solving and a PO token; this needs a
/// DES decrypt of one string.
///
/// Ported from BitChord's GPL-3.0 `JioSaavnService.swift`, rewritten without its
/// module dependencies.
struct SaavnSong: Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let duration: TimeInterval
    let artworkURL: URL?
    /// DES-encrypted `encrypted_media_url`; decrypted when the track is played.
    let encryptedMediaURL: String
    let supports320: Bool
    let isExplicit: Bool
}

enum JioSaavn {
    static let baseURL = URL(string: "https://www.jiosaavn.com/api.php")!

    /// The headers the Android client sends. The forwarded-for address keeps
    /// the catalogue answering with the Indian rights set.
    private static let headers: [String: String] = [
        "Accept": "application/json",
        "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36",
        "X-Forwarded-For": "49.36.0.1",
        "X-Real-IP": "49.36.0.1",
        "Accept-Language": "en-IN,en;q=0.9",
        "Cookie": "explicit_content=1",
    ]

    static func search(_ query: String, limit: Int = 30) async throws -> [SaavnSong] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let data = try await get([
            ("__call", "search.getResults"),
            ("q", trimmed),
            ("p", "1"),
            ("n", "\(limit)"),
        ])
        return parseSearch(data)
    }

    /// The best URL this track really has, already decrypted.
    static func streamURL(for song: SaavnSong) async throws -> (url: URL, kbps: Int?) {
        // The catalogue's own copy is authoritative — it knows whether a 320
        // rendition exists, and asking the CDN for one that does not yields
        // nothing.
        let decrypted = decrypt(song.encryptedMediaURL)
        if let stream = selectBest(decryptedURL: decrypted, supports320: song.supports320),
           let url = URL(string: stream.url) {
            return (url, stream.kbps)
        }
        // Falls back to the details call, which can know a fresher URL.
        let data = try await get([("__call", "song.getDetails"), ("pids", song.id)])
        guard let fresh = parseDetails(data),
              let stream = selectBest(decryptedURL: decrypt(fresh.encryptedMediaURL), supports320: fresh.supports320),
              let url = URL(string: stream.url)
        else { throw JioSaavnError.noStream }
        return (url, stream.kbps)
    }

    // MARK: - Parsing (pure)

    static func parseSearch(_ data: Data) -> [SaavnSong] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = object["results"] as? [[String: Any]]
        else { return [] }
        return results.compactMap(song(from:))
    }

    static func parseDetails(_ data: Data) -> SaavnSong? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let songs = object["songs"] as? [[String: Any]], let first = songs.first {
            return song(from: first)
        }
        // `song.getDetails` answers with a map keyed by the id asked for.
        for value in object.values {
            if let dictionary = value as? [String: Any], let song = song(from: dictionary) {
                return song
            }
        }
        return nil
    }

    private static func song(from dictionary: [String: Any]) -> SaavnSong? {
        guard let id = string(dictionary["id"]), !id.isEmpty else { return nil }
        let more = dictionary["more_info"] as? [String: Any] ?? [:]
        let title = unescape(string(dictionary["title"]) ?? "")
        guard !title.isEmpty else { return nil }

        var artist = ""
        if let map = more["artistMap"] as? [String: Any],
           let primaries = map["primary_artists"] as? [[String: Any]] {
            artist = primaries.compactMap { unescape(string($0["name"]) ?? "") }.joined(separator: ", ")
        }
        if artist.isEmpty, let names = more["artist"] as? String {
            artist = unescape(names)
        }

        let durationText = string(more["duration"]) ?? string(dictionary["duration"]) ?? ""
        let image = string(dictionary["image"]) ?? ""

        return SaavnSong(
            id: id,
            title: title,
            artist: artist,
            album: unescape(string(more["album"]) ?? ""),
            duration: TimeInterval(Double(durationText) ?? 0),
            artworkURL: URL(string: image.replacingOccurrences(of: "150x150", with: "500x500")),
            encryptedMediaURL: string(more["encrypted_media_url"]) ?? "",
            supports320: (string(more["320kbps"]) ?? "").lowercased() == "true",
            isExplicit: (string(dictionary["explicit_content"]) ?? "") == "1"
        )
    }

    private static func string(_ value: Any?) -> String? {
        switch value {
        case let text as String: return text
        case let number as NSNumber: return number.stringValue
        default: return nil
        }
    }

    /// The API HTML-escapes text: `Tum Hi Ho (From &quot;Aashiqui 2&quot;)`.
    static func unescape(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = text
        for (entity, character) in [
            ("&quot;", "\""), ("&#039;", "'"), ("&#39;", "'"), ("&apos;", "'"),
            ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&"),
        ] {
            result = result.replacingOccurrences(of: entity, with: character)
        }
        return result
    }

    /// Picks the highest rendition the catalogue admits to, without losing URL
    /// parameters. A 96 kbps stream is never labelled 320.
    static func selectBest(decryptedURL: String, supports320: Bool) -> (url: String, kbps: Int?)? {
        guard !decryptedURL.isEmpty else { return nil }
        guard let match = decryptedURL.range(of: "_(48|96|160|320)\\.(mp4|aac|mp3)", options: [.regularExpression, .caseInsensitive]) else {
            return (decryptedURL, nil)
        }
        let matched = String(decryptedURL[match])
        let offered = Int(matched.dropFirst().prefix(while: { $0.isNumber })) ?? 0
        guard supports320 else { return (decryptedURL, offered > 0 ? offered : nil) }
        let fileExtension = matched.split(separator: ".").last.map(String.init) ?? "mp4"
        let upgraded = decryptedURL.replacingCharacters(in: match, with: "_320." + fileExtension)
        return (upgraded, 320)
    }

    /// `encrypted_media_url` is DES-ECB (PKCS#5) under the public key `38346591`.
    /// CommonCrypto has no Swift-only equivalent — DES is not in CryptoKit.
    static func decrypt(_ encrypted: String) -> String {
        guard !encrypted.isEmpty, let input = Data(base64Encoded: encrypted, options: .ignoreUnknownCharacters) else {
            return ""
        }
        let key = Array("38346591".utf8)
        var output = [UInt8](repeating: 0, count: input.count + kCCBlockSizeDES)
        var produced = 0
        let status = input.withUnsafeBytes { raw -> Int32 in
            guard let base = raw.baseAddress else { return Int32(kCCParamError) }
            return Int32(CCCrypt(
                CCOperation(kCCDecrypt),
                CCAlgorithm(kCCAlgorithmDES),
                CCOptions(kCCOptionPKCS7Padding | kCCOptionECBMode),
                key, kCCKeySizeDES, nil,
                base, input.count,
                &output, output.count, &produced
            ))
        }
        guard status == kCCSuccess else { return "" }
        return String(decoding: output.prefix(produced), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Transport

    private static func get(_ call: [(String, String)]) async throws -> Data {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        let common: [(String, String)] = [
            ("_format", "json"), ("_marker", "0"), ("api_version", "4"), ("ctx", "android"),
        ]
        components.queryItems = (call.prefix(1) + common + call.dropFirst()).map { URLQueryItem(name: $0.0, value: $0.1) }
        // `+` must not reach the server as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw JioSaavnError.badResponse }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard status == 200 else { throw JioSaavnError.http(status) }
        return data
    }
}

enum JioSaavnError: LocalizedError {
    case http(Int)
    case noStream
    case badResponse

    var errorDescription: String? {
        switch self {
        case .http(let code): return "JioSaavn answered \(code)"
        case .noStream: return "No playable stream for that track"
        case .badResponse: return "JioSaavn sent something unreadable"
        }
    }
}
