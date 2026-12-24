import Foundation

/// What YouTube Music publishes about a song beyond its title: the release date, the credits and
/// the label. It is read from the same player answer that playback uses, with no sign-in needed.
///
/// Official songs carry their credits in the description, in lines such as `Released on: 2024-01-05`,
/// `Composer: Name` and `Provided to YouTube by Label`. Those lines are parsed here, and the
/// microformat gives the category and the upload date.
struct TrackMetadata: Equatable {
    var releaseDate: String?
    var label: String?
    var composers: [String] = []
    var lyricists: [String] = []
    var category: String?
    var views: String?

    var isEmpty: Bool {
        releaseDate == nil && label == nil && composers.isEmpty && lyricists.isEmpty
            && category == nil && views == nil
    }

    /// The rows the Song info sheet shows, in the sheet's own label and value form.
    var rows: [(String, String)] {
        var found: [(String, String)] = []
        if let releaseDate { found.append(("Released", releaseDate)) }
        if let label { found.append(("Label", label)) }
        if !composers.isEmpty { found.append(("Composer", composers.joined(separator: ", "))) }
        if !lyricists.isEmpty { found.append(("Lyricist", lyricists.joined(separator: ", "))) }
        if let category { found.append(("Category", category)) }
        if let views { found.append(("YouTube views", views)) }
        return found
    }

    /// Pulls the fields out of a player answer. Pure, so it can be tested on a saved answer.
    static func parse(_ json: [String: Any]) -> TrackMetadata {
        var result = TrackMetadata()

        let details = json["videoDetails"] as? [String: Any] ?? [:]
        if let count = details["viewCount"] as? String, let number = Int(count) {
            result.views = Self.grouped(number)
        }

        let micro = (json["microformat"] as? [String: Any])?["playerMicroformatRenderer"] as? [String: Any] ?? [:]
        result.category = micro["category"] as? String
        if let date = micro["publishDate"] as? String ?? micro["uploadDate"] as? String {
            result.releaseDate = Self.readable(date)
        }

        let description = details["shortDescription"] as? String ?? ""
        for raw in description.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let value = Self.value(of: line, after: ["Released on:", "Released:"]) {
                result.releaseDate = Self.readable(value)
            } else if let value = Self.value(of: line, after: ["Provided to YouTube by "]) {
                result.label = value
            } else if let value = Self.value(of: line, after: ["Composer:", "Composers:", "Composed by:"]) {
                result.composers = Self.names(value)
            } else if let value = Self.value(of: line, after: ["Lyricist:", "Lyricists:", "Lyrics by:", "Writer:", "Writers:"]) {
                result.lyricists = Self.names(value)
            }
        }
        return result
    }

    /// Fetches the metadata for a YouTube Music video. Nil when the answer cannot be read.
    static func load(videoID: String) async -> TrackMetadata? {
        var request = URLRequest(url: URL(string: "https://music.youtube.com/youtubei/v1/player?key=\(InnerTube.apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.timeoutInterval = 15
        let body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB_REMIX",
                    "clientVersion": InnerTube.clientVersion,
                    "hl": "en",
                    "gl": "US",
                ],
            ],
            "videoId": videoID,
            "contentCheckOk": true,
            "racyCheckOk": true,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        request.httpBody = data
        do {
            let (reply, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try JSONSerialization.jsonObject(with: reply) as? [String: Any] else {
                Trace.mark("metadata: no answer for \(videoID)")
                return nil
            }
            let parsed = parse(json)
            Trace.mark("metadata: \(parsed.isEmpty ? "empty" : "\(parsed.rows.count) rows") for \(videoID)")
            return parsed.isEmpty ? nil : parsed
        } catch {
            Trace.mark("metadata: failed for \(videoID)")
            return nil
        }
    }

    // MARK: - Helpers

    private static func value(of line: String, after prefixes: [String]) -> String? {
        for prefix in prefixes where line.hasPrefix(prefix) {
            let value = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            return value.isEmpty ? nil : value
        }
        return nil
    }

    /// `A, B & C` becomes three names; a run of spaces is collapsed.
    private static func names(_ text: String) -> [String] {
        text
            .replacingOccurrences(of: " & ", with: ", ")
            .replacingOccurrences(of: " and ", with: ", ")
            .components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// `2024-01-05` (or with a time after it) becomes `5 Jan 2024`. Anything else is shown as given.
    private static func readable(_ text: String) -> String {
        let day = String(text.prefix(10))
        let input = DateFormatter()
        input.locale = Locale(identifier: "en_US_POSIX")
        input.dateFormat = "yyyy-MM-dd"
        guard let date = input.date(from: day) else { return text }
        let output = DateFormatter()
        output.locale = Locale(identifier: "en_GB")
        output.dateFormat = "d MMM yyyy"
        return output.string(from: date)
    }

    private static func grouped(_ number: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US")
        return formatter.string(from: NSNumber(value: number)) ?? "\(number)"
    }
}
