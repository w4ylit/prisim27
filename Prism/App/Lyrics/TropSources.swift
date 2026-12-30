import Foundation
import SwiftyTube

// Lyrics sources ported from Trop (GPL-3.0, github.com/SwiftyMedia/Trop): YouTube Music's own Lyrics tab,
// lrc.red, and Unison. They use Trop's matching rules, so a provider accepts the same songs as in Trop.
// The parsers are Prism's (`LyricParser`, `TTMLLines`), and the output is Prism's `LyricLine`.

/// The matching rules every metadata-based provider uses to decide a result is the requested song.
enum TropLyricsMatching {
    private static let decoratorPattern = #"(?i)\b(?:official|video|lyrics?|mv|m/v|hd|hq|4k|visualizer|visualiser|audio\s+only|sing[- ]?along)\b"#
    private static let disqualifyingVariants = ["live", "remix", "acoustic", "instrumental", "karaoke", "sped up", "slowed", "nightcore", "cover"]

    static func normalize(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .replacingOccurrences(of: #"[\[\]{}()<>「」『』【】]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    static func coreTitle(_ value: String) -> String {
        let withoutDecorators = value
            .replacingOccurrences(of: #"(?i)[(\[\{](?:[^)\]}]*)(?:\)|\]|\})"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: decoratorPattern, with: " ", options: .regularExpression)
        return normalize(withoutDecorators)
    }

    static func titleMatches(_ requested: String, _ candidate: String) -> Bool {
        let requestedNormalized = normalize(requested)
        let candidateNormalized = normalize(candidate)
        guard !requestedNormalized.isEmpty, !candidateNormalized.isEmpty else { return false }
        if requestedNormalized == candidateNormalized { return true }
        if isDisqualifiedVariant(requested, candidate) { return false }
        return coreTitle(requested) == coreTitle(candidate)
    }

    static func artistMatches(_ requested: String, _ candidate: String) -> Bool {
        let requestedNames = names(requested)
        let candidateNames = names(candidate)
        guard !requestedNames.isEmpty, !candidateNames.isEmpty else { return requestedNames.isEmpty }
        return requestedNames.contains { wanted in
            candidateNames.contains { found in
                wanted == found || (wanted.count >= 4 && found.count >= 4 && (wanted.contains(found) || found.contains(wanted)))
            }
        }
    }

    /// A missing length on either side does not reject a result; a known one must be within tolerance.
    static func durationMatches(_ requested: Int?, _ candidate: Double, tolerance: Double = 10) -> Bool {
        guard let requested, requested > 0, candidate > 0 else { return true }
        return abs(candidate - Double(requested)) <= tolerance
    }

    static func isDisqualifiedVariant(_ requested: String, _ candidate: String) -> Bool {
        let wanted = normalize(requested)
        let found = normalize(candidate)
        return disqualifyingVariants.contains { found.contains($0) && !wanted.contains($0) }
    }

    private static func names(_ value: String) -> [String] {
        value
            .components(separatedBy: ",")
            .flatMap { $0.split(whereSeparator: { $0.isWhitespace || $0 == "&" || $0 == "/" || $0 == "+" }) }
            .map { normalize(String($0)) }
            .filter { !$0.isEmpty }
    }
}

enum TropSources {
    /// The one InnerTube client for YouTube Music, as Trop had it. Built only when the SwiftyTube
    /// switch is on, so a user who has not turned it on never touches the network through it.
    private static let music = InnerTubeClient(config: .music)

    // MARK: - YouTube Music

    /// YouTube Music's own Lyrics tab, found by the song's id, so it cannot pick a different song.
    /// Gated by the Dev switch: with it off this returns nil and nothing is requested.
    static func youTubeMusic(videoID: String) async -> LyricsDocument? {
        guard PortSwitches.shared.swiftyTube,
              videoID.count == 11, !videoID.hasPrefix("local:"),
              let lyrics = try? await music.youTubeMusicLyrics(videoId: videoID)
        else { return nil }

        if lyrics.isSynced {
            let lines = lyrics.lines
                // An empty line is an instrumental stretch; the document turns it into dots.
                .map { LyricLine(time: $0.start, text: $0.text) }
                .sorted { $0.time < $1.time }
            return lines.isEmpty ? nil : LyricsDocument(lines: lines, source: .youTubeMusic)
        }
        let plain = LyricParser.plainLines(lyrics.text)
        return plain.isEmpty ? nil : LyricsDocument(lines: plain, source: .youTubeMusic)
    }

    // MARK: - lrc.red

    private struct LRCredSearch: Decodable {
        let results: [LRCredResult]
    }

    private struct LRCredResult: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let lyricsUrl: String?

        // lrc.red answers in snake_case; without these keys every candidate decoded as nil.
        enum CodingKeys: String, CodingKey {
            case trackName = "track_name"
            case artistName = "artist_name"
            case duration
            case lyricsUrl
        }
    }

    static func lrcRed(title: String, artist: String, duration: TimeInterval) async -> LyricsDocument? {
        guard var components = URLComponents(string: "https://lrc.red/api/v1") else { return nil }
        components.queryItems = [URLQueryItem(name: "q", value: "\(title) \(artist)")]
        guard let url = components.url,
              let body = await RemoteLyrics.get(url),
              let search = try? JSONDecoder().decode(LRCredSearch.self, from: body)
        else { return nil }

        let seconds = duration > 0 ? Int(duration) : nil
        guard let hit = search.results.first(where: { candidate in
            guard let trackName = candidate.trackName, let artistName = candidate.artistName else { return false }
            return TropLyricsMatching.titleMatches(title, trackName)
                && TropLyricsMatching.artistMatches(artist, artistName)
                && TropLyricsMatching.durationMatches(seconds, candidate.duration ?? 0)
        }), let lyricsURL = hit.lyricsUrl,
              let resolved = URL(string: lyricsURL.hasPrefix("/") ? "https://lrc.red\(lyricsURL)" : lyricsURL),
              let raw = await RemoteLyrics.get(resolved),
              let text = String(data: raw, encoding: .utf8)
        else { return nil }

        return document(parseAny(text), source: .lrcRed)
    }

    // MARK: - Unison

    private static let unisonBase = "https://unison.boidu.dev"
    private static let maxVariantsToCheck = 8

    static func unison(title: String, artist: String, album: String?, duration: TimeInterval, videoID: String?) async -> LyricsDocument? {
        if let videoID, !videoID.isEmpty,
           let lines = await unisonByVideo(videoID), !lines.isEmpty {
            return document(lines, source: .unison)
        }

        var items = [URLQueryItem(name: "song", value: title), URLQueryItem(name: "artist", value: artist)]
        if let album { items.append(URLQueryItem(name: "album", value: album)) }
        if duration > 0 { items.append(URLQueryItem(name: "duration", value: String(Int(duration)))) }
        guard let data = await unisonPayload(items) else { return nil }

        // Metadata lookups are fuzzy: reject a result that is clearly another song.
        if let song = data["song"] as? String, !TropLyricsMatching.titleMatches(title, song) { return nil }
        if let found = data["artist"] as? String, !TropLyricsMatching.artistMatches(artist, found) { return nil }
        return document(unisonLines(data), source: .unison)
    }

    private static func unisonByVideo(_ videoID: String) async -> [LyricLine]? {
        guard let data = await unisonPayload([URLQueryItem(name: "v", value: videoID)]) else { return nil }
        let lines = unisonLines(data)
        guard !lines.isEmpty else { return nil }
        guard !lines.contains(where: { $0.isTimed }) else { return lines }

        // Unison ranks by votes, so a plain version can outrank a synced one: prefer a synced variant.
        return await unisonSyncedVariant(videoID) ?? lines
    }

    private static func unisonSyncedVariant(_ videoID: String) async -> [LyricLine]? {
        guard let url = URL(string: "\(unisonBase)/lyrics/variants/\(videoID)"),
              let json = await unisonJSON(url),
              json["success"] as? Bool == true,
              let variants = json["data"] as? [[String: Any]] else { return nil }
        for variant in variants.prefix(maxVariantsToCheck) {
            let lines = unisonLines(variant)
            if lines.contains(where: { $0.isTimed }) { return lines }
        }
        return nil
    }

    private static func unisonPayload(_ items: [URLQueryItem]) async -> [String: Any]? {
        guard var components = URLComponents(string: "\(unisonBase)/lyrics") else { return nil }
        components.queryItems = items
        guard let url = components.url, let json = await unisonJSON(url),
              json["success"] as? Bool == true,
              let data = json["data"] as? [String: Any] else { return nil }
        return data
    }

    private static func unisonLines(_ data: [String: Any]) -> [LyricLine] {
        guard let raw = data["lyrics"] as? String, !raw.isEmpty else { return [] }
        return parseAny(raw)
    }

    private static func unisonJSON(_ url: URL) async -> [String: Any]? {
        guard let body = await RemoteLyrics.get(url) else { return nil }
        return try? JSONSerialization.jsonObject(with: body) as? [String: Any]
    }

    // MARK: - Shared

    /// LRC or TTML by content, otherwise plain lines (untimed, shown without following the audio).
    static func parseAny(_ raw: String) -> [LyricLine] {
        let text = LyricParser.unescapedMarkup(raw)
        let looksLikeTTML = text.range(of: "<tt", options: .caseInsensitive) != nil
            || text.range(of: "<p", options: .caseInsensitive) != nil
        if looksLikeTTML {
            let ttml = TTMLLines.parse(text)
            if !ttml.isEmpty { return ttml }
        }
        let timed = LyricParser.parseLRC(text)
        if !timed.isEmpty { return timed }
        return LyricParser.plainLines(text)
    }

    private static func document(_ lines: [LyricLine], source: LyricsDocument.Source) -> LyricsDocument? {
        lines.isEmpty ? nil : LyricsDocument(lines: lines, source: source)
    }
}
