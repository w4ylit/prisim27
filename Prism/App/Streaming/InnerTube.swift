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
        return URL(string: urlString)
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
