import Foundation

/// A track YouTube Music knows about but we do not have on disk.
struct RemoteTrack: Identifiable, Hashable {
    let id: String          // videoId
    let title: String
    let artist: String
    let album: String
    let duration: TimeInterval
    let artworkURL: URL?
}

/// The smallest useful InnerTube client: anonymous WEB_REMIX, search only.
///
/// No credentials, no account, no sign-in — which is also why it cannot touch
/// the user's library yet. Everything here is `async` and Foundation-only, so
/// it compiles at the iOS 15 floor and can be unit-tested without a network.
/// The visitor id YouTube issues on first contact.
///
/// Every browse response carries one in `responseContext`. Sending it back with
/// later requests — especially `player` — is what keeps the session looking like
/// one machine instead of a new stranger per request.
enum VisitorData {
    private static let lock = NSLock()
    private static var stored: String?

    static var current: String? {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    /// Pulled out of any answer that carries it, quietly.
    static func remember(from json: [String: Any]) {
        guard let context = json["responseContext"] as? [String: Any],
              let value = context["visitorData"] as? String,
              !value.isEmpty
        else { return }
        lock.lock()
        let changed = stored != value
        stored = value
        lock.unlock()
        if changed { Trace.mark("visitor captured") }
    }
}

enum InnerTube {
    /// The public web key that the music.youtube.com bundle ships. Not a
    /// secret: it is embedded in the site. It can and does get rotated, which
    /// is why it lives in one place.
    static let apiKey = "AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8"

    /// WEB_REMIX is the YouTube Music web client. The version string is
    /// cosmetic; the API does not validate it tightly.
    static let clientVersion = "1.20240101.00.00"

    /// `params` for "songs only" in a search — base64 protobuf. Songs come back
    /// without the video noise that makes a music search feel wrong.
    static let songsFilter = "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D"

    static func search(_ query: String, limit: Int = 30) async throws -> [RemoteTrack] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var request = URLRequest(url: URL(string: "https://music.youtube.com/youtubei/v1/search?key=\(apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.timeoutInterval = 15
        for (field, value) in await YouTubeAuth.headers() {
            request.setValue(value, forHTTPHeaderField: field)
        }

        let body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB_REMIX",
                    "clientVersion": clientVersion,
                    "hl": "en",
                    "gl": "US",
                ],
            ],
            "query": trimmed,
            "params": songsFilter,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw InnerTubeError.http((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InnerTubeError.malformed
        }
        return Array(parseTrackRenders(in: json).prefix(limit))
    }

    // MARK: - Parsing (pure, and tested)

    /// Walks the response for `musicResponsiveListItemRenderer` nodes. InnerTube
    /// nests these differently by endpoint and by day, so a recursive search is
    /// more durable than a fixed path.
    static func parseTrackRenders(in json: [String: Any]) -> [RemoteTrack] {
        var found: [RemoteTrack] = []
        collectRenders(in: json, into: &found)
        return found
    }

    private static func collectRenders(in node: Any, into found: inout [RemoteTrack]) {
        if let dictionary = node as? [String: Any] {
            if let render = dictionary["musicResponsiveListItemRenderer"] as? [String: Any],
               let track = track(from: render) {
                found.append(track)
            }
            for value in dictionary.values {
                collectRenders(in: value, into: &found)
            }
        } else if let array = node as? [Any] {
            for value in array {
                collectRenders(in: value, into: &found)
            }
        }
    }

    static func track(from render: [String: Any]) -> RemoteTrack? {
        guard let id = videoID(in: render) else { return nil }

        let columns = flexColumns(in: render)
        guard let titleRun = columns.first, !titleRun.isEmpty else { return nil }
        let title = titleRun.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        // Second column: "Song · Artist · Album · 3:45" as separate runs, with
        // the separators as their own runs. Kind labels are dropped.
        let details = columns.count > 1 ? columns[1].map(\.text) : []
        var duration: TimeInterval = 0
        var fields: [String] = []
        for (index, text) in details.enumerated() {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == "•" || trimmed == "·" { continue }
            if index == 0 && kindLabels.contains(trimmed) { continue }
            if let seconds = seconds(from: trimmed) {
                duration = seconds
                continue
            }
            fields.append(trimmed)
        }

        return RemoteTrack(
            id: id,
            title: title,
            artist: fields.first ?? "",
            album: fields.count > 1 ? fields[1] : "",
            duration: duration,
            artworkURL: largestThumbnail(in: render)
        )
    }


    // MARK: - Up next (YouTube Music's own queue)

    /// The radio queue YouTube Music would play after this track.
    ///
    /// This is the half BitChord borrows: the audio comes from a scraper, but the
    /// **order** is not invented — it is the service's own "up next", so what
    /// follows is the track the listener would have got there, not a similar
    /// title picked by us.
    static func nextUp(videoID: String, limit: Int = 25) async throws -> [RemoteTrack] {
        guard !videoID.isEmpty else { return [] }

        var request = URLRequest(url: URL(string: "https://music.youtube.com/youtubei/v1/next?key=\(apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.timeoutInterval = 15
        for (field, value) in await YouTubeAuth.headers() {
            request.setValue(value, forHTTPHeaderField: field)
        }

        let body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB_REMIX",
                    "clientVersion": clientVersion,
                    "hl": "en",
                    "gl": "US",
                ],
            ],
            "videoId": videoID,
            // The radio the web client builds for a single song. Without a
            // playlist id the answer is the watch-next panel only, which carries
            // far fewer entries.
            "playlistId": "RDAMVM" + videoID,
            "isAudioOnly": true,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw InnerTubeError.http((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InnerTubeError.malformed
        }
        let items = parsePanelRenders(in: json).filter { $0.id != videoID }
        return Array(items.prefix(limit))
    }

    /// Walks for `playlistPanelVideoRenderer`, for the same reason the search
    /// parser walks: the path to it differs between answers and changes without
    /// notice. A wrapper renderer holds the primary one, which the walk reaches.
    static func parsePanelRenders(in json: [String: Any]) -> [RemoteTrack] {
        var found: [RemoteTrack] = []
        var seen = Set<String>()
        func walk(_ node: Any) {
            if let dictionary = node as? [String: Any] {
                if let render = dictionary["playlistPanelVideoRenderer"] as? [String: Any],
                   let track = panelTrack(from: render),
                   !seen.contains(track.id) {
                    seen.insert(track.id)
                    found.append(track)
                }
                for value in dictionary.values { walk(value) }
            } else if let array = node as? [Any] {
                for value in array { walk(value) }
            }
        }
        walk(json)
        return found
    }

    static func panelTrack(from render: [String: Any]) -> RemoteTrack? {
        guard let id = render["videoId"] as? String, !id.isEmpty else { return nil }
        guard let title = text(of: render["title"]), !title.isEmpty else { return nil }

        // Byline runs read "Artist • Topic" or "Artist • Album" with the
        // separators as their own runs; the first name is the one worth keeping.
        let byline = text(of: render["longBylineText"]) ?? ""
        let artist = byline
            .split(separator: "•")
            .first
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        let duration = text(of: render["lengthText"]).flatMap { seconds(from: $0) } ?? 0

        return RemoteTrack(
            id: id,
            title: title,
            artist: artist,
            album: "",
            duration: duration,
            artworkURL: largestThumbnail(in: render)
        )
    }

    /// A text node is either `{simpleText}` or `{runs:[{text}]}`, and which one
    /// it is has changed between answers.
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

    private static let kindLabels: Set<String> = ["Song", "Video", "Album", "Playlist", "Single", "EP", "Artist"]

    private static func flexColumns(in render: [String: Any]) -> [[Run]] {
        guard let raw = render["flexColumns"] as? [Any] else { return [] }
        return raw.compactMap { column in
            guard let dict = column as? [String: Any],
                  let flex = dict["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
                  let text = flex["text"] as? [String: Any],
                  let runs = text["runs"] as? [[String: Any]]
            else { return nil }
            return runs.map { Run(text: $0["text"] as? String ?? "") }
        }
    }

    struct Run {
        let text: String
    }

    private static func videoID(in render: [String: Any]) -> String? {
        if let item = render["playlistItemData"] as? [String: Any],
           let id = item["videoId"] as? String,
           !id.isEmpty {
            return id
        }
        // Otherwise the watch endpoint inside the title's navigation data.
        var id: String?
        func walk(_ node: Any) {
            guard id == nil else { return }
            if let dictionary = node as? [String: Any] {
                if let watch = dictionary["watchEndpoint"] as? [String: Any],
                   let candidate = watch["videoId"] as? String,
                   !candidate.isEmpty {
                    id = candidate
                    return
                }
                for value in dictionary.values { walk(value) }
            } else if let array = node as? [Any] {
                for value in array { walk(value) }
            }
        }
        walk(render)
        return id
    }

    /// "3:45" or "1:02:44" → seconds. Anything else is not a duration.
    static func seconds(from text: String) -> TimeInterval? {
        let parts = text.split(separator: ":")
        guard (2...3).contains(parts.count) else { return nil }
        var total: TimeInterval = 0
        for part in parts {
            guard let value = Int(part), value >= 0 else { return nil }
            total = total * 60 + TimeInterval(value)
        }
        return total > 0 ? total : nil
    }

    /// Google's image service encodes the size in the URL (`=w60-h60-l90`). Asking for
    /// the size the server happened to send is why covers looked soft; rewriting the
    /// suffix asks for the size the screen actually needs.
    static func upgradedThumbnail(_ url: String) -> String {
        guard url.contains("googleusercontent") || url.contains("ggpht") else { return url }
        guard let range = url.range(of: "=w[0-9]+-h[0-9]+.*", options: .regularExpression) else { return url }
        return url.replacingCharacters(in: range, with: "=w1200-h1200-l99-k-nd")
    }

    private static func largestThumbnail(in render: [String: Any]) -> URL? {
        var best: (width: Int, url: String)?
        func walk(_ node: Any) {
            if let dictionary = node as? [String: Any] {
                if let urlString = dictionary["url"] as? String,
                   urlString.contains("googleusercontent") || urlString.contains("ggpht") {
                    let width = (dictionary["width"] as? Int) ?? 0
                    if best == nil || width > (best?.width ?? -1) {
                        best = (width, urlString)
                    }
                }
                for value in dictionary.values { walk(value) }
            } else if let array = node as? [Any] {
                for value in array { walk(value) }
            }
        }
        walk(render)
        guard let urlString = best?.url else { return nil }
        return URL(string: Self.upgradedThumbnail(urlString))
    }
}

enum InnerTubeError: LocalizedError {
    case http(Int)
    case malformed

    var errorDescription: String? {
        switch self {
        case .http(let code): return "YouTube Music answered \(code)"
        case .malformed: return "YouTube Music sent something unreadable"
        }
    }
}
