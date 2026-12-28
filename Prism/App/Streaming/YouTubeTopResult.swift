import Foundation

/// YouTube Music's own "top result" for a query.
///
/// Search returns a `musicCardShelfRenderer` above everything else — the thing the web
/// client draws as one large card. It is a different shape from the list items the rest
/// of the app parses, and it is the *only* result YouTube Music itself considers the
/// answer, which makes it worth scraping rather than inventing a heuristic over ours.
struct YouTubeTopResult: Identifiable, Hashable {
    let id: String
    let title: String
    /// The line as shown: kind, artist, and whatever else the card says, joined with dots.
    let subtitle: String
    /// The artist alone. What a song played from this card is searched by, so the kind
    /// ("Song", "Video") and the counts must never reach it.
    let artist: String
    /// The album of a song card, when its subtitle names one. Empty otherwise.
    let album: String
    /// Present when the card is an album, playlist or artist that can be opened.
    let browseID: String?
    /// Present when the card is a song.
    let videoID: String?
    let artworkURL: URL?
}

enum YouTubeTop {
    /// Asked with whoever is signed in, so a personal library shapes the answer.
    static func result(for query: String) async throws -> YouTubeTopResult? {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }

        var request = URLRequest(url: URL(string: "https://music.youtube.com/youtubei/v1/search?key=\(InnerTube.apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.timeoutInterval = 15
        for (field, value) in await YouTubeAuth.headers() {
            request.setValue(value, forHTTPHeaderField: field)
        }

        var client: [String: Any] = [
            "clientName": "WEB_REMIX",
            "clientVersion": InnerTube.clientVersion,
            "hl": "en",
            "gl": "US",
        ]
        if let visitor = VisitorData.current { client["visitorData"] = visitor }

        let body: [String: Any] = [
            "context": ["client": client],
            "query": query,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw InnerTubeError.http((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InnerTubeError.malformed
        }
        VisitorData.remember(from: json)
        return parse(json)
    }

    /// Pure, so the card can be tested against a fixture.
    static func parse(_ json: [String: Any]) -> YouTubeTopResult? {
        guard let card = firstCard(in: json) else { return nil }
        guard let title = text(of: card["title"]), !title.isEmpty else { return nil }

        // YouTube Music puts the kind and the artist in the subtitle runs, separated
        // by dots: "Song · Artist" or "Album · Artist".
        var runs: [String] = []
        if let subtitle = card["subtitle"] as? [String: Any],
           let list = subtitle["runs"] as? [[String: Any]] {
            runs = list.compactMap { $0["text"] as? String }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0 != "•" && $0 != "·" }
        }

        // The card's own link is on its title and on the card's tap. The subtitle runs point
        // at the artists, which is not what the card is — the same confusion that made an
        // album open its artist, in the place where the player's links are resolved.
        var videoID: String?
        var browseID: String?
        func collect(_ node: Any) {
            walkEndpoints(node) { endpoint in
                if videoID == nil, let id = endpoint["videoId"] as? String, !id.isEmpty { videoID = id }
                if browseID == nil, let id = endpoint["browseId"] as? String, !id.isEmpty { browseID = id }
            }
        }
        if let tap = card["onTap"] { collect(tap) }
        if videoID == nil, browseID == nil, let title = card["title"] { collect(title) }
        if videoID == nil, browseID == nil {
            var rest = card
            rest.removeValue(forKey: "subtitle")
            collect(rest)
        }

        guard let id = browseID ?? videoID else { return nil }
        return YouTubeTopResult(
            id: id,
            title: title,
            subtitle: runs.joined(separator: " · "),
            artist: artistName(in: runs),
            album: albumName(in: runs, artist: artistName(in: runs)),
            browseID: browseID,
            videoID: videoID,
            artworkURL: thumbnail(in: card)
        )
    }

    // MARK: - Bits

    /// The kind words a card puts first in its subtitle. They describe the card, not the artist.
    private static let kinds: Set<String> = [
        "song", "video", "album", "single", "ep", "playlist", "artist", "profile",
        "mixtape", "episode", "podcast",
    ]

    /// The album from a song card's subtitle: the first run after the artist that names an album. A
    /// running time, a count, a year or a kind word is skipped. "Song · Artist · Album · 2019" gives "Album";
    /// "Song · Artist · 3:45" gives "".
    static func albumName(in runs: [String], artist: String) -> String {
        guard !artist.isEmpty, let index = runs.firstIndex(of: artist) else { return "" }
        for run in runs.dropFirst(index + 1) {
            if run.contains(":") { continue }
            if kinds.contains(run.lowercased()) { continue }
            if InnerTube.isAlbumSegment(run) { return run }
        }
        return ""
    }

    /// The artist from a subtitle's runs: the first run that is neither a kind word, a joiner,
    /// a running time, nor a play or view count. "Song · Artist · 3:45" gives "Artist";
    /// "Video · Artist · 1.2M views" gives "Artist".
    static func artistName(in runs: [String]) -> String {
        for run in runs {
            let lower = run.lowercased()
            if kinds.contains(lower) || ["•", "·", ",", "&"].contains(run) { continue }
            if run.range(of: #"^\d{1,2}:\d{2}(:\d{2})?$"#, options: .regularExpression) != nil { continue }
            let isCount = run.range(of: #"\d"#, options: .regularExpression) != nil
                && ["view", "play", "listener", "subscriber", "reproducc"].contains { lower.contains($0) }
            if isCount { continue }
            return run
        }
        return ""
    }

    private static func firstCard(in node: Any) -> [String: Any]? {
        if let dictionary = node as? [String: Any] {
            if let card = dictionary["musicCardShelfRenderer"] as? [String: Any] { return card }
            for value in dictionary.values {
                if let found = firstCard(in: value) { return found }
            }
        } else if let array = node as? [Any] {
            for value in array {
                if let found = firstCard(in: value) { return found }
            }
        }
        return nil
    }

    private static func text(of node: Any?) -> String? {
        guard let dictionary = node as? [String: Any] else { return nil }
        if let simple = dictionary["simpleText"] as? String, !simple.isEmpty { return simple }
        if let runs = dictionary["runs"] as? [[String: Any]] {
            let joined = runs.compactMap { $0["text"] as? String }.joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    private static func walkEndpoints(_ node: Any, visit: ([String: Any]) -> Void) {
        if let dictionary = node as? [String: Any] {
            if let watch = dictionary["watchEndpoint"] as? [String: Any] { visit(watch) }
            if let browse = dictionary["browseEndpoint"] as? [String: Any] { visit(browse) }
            for value in dictionary.values { walkEndpoints(value, visit: visit) }
        } else if let array = node as? [Any] {
            for value in array { walkEndpoints(value, visit: visit) }
        }
    }

    private static func thumbnail(in node: Any) -> URL? {
        var best: (width: Int, url: String)?
        func walk(_ value: Any) {
            if let dictionary = value as? [String: Any] {
                if let urlString = dictionary["url"] as? String,
                   urlString.contains("googleusercontent") || urlString.contains("ggpht") {
                    let width = (dictionary["width"] as? Int) ?? 0
                    if best == nil || width > (best?.width ?? -1) { best = (width, urlString) }
                }
                for child in dictionary.values { walk(child) }
            } else if let array = value as? [Any] {
                for child in array { walk(child) }
            }
        }
        walk(node)
        guard let urlString = best?.url else { return nil }
        return URL(string: InnerTube.upgradedThumbnail(urlString))
    }
}
