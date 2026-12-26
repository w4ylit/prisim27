import Foundation

/// The artist inside a YouTube Music subtitle.
///
/// YouTube Music writes a row's second line in parts: "Song • Radiohead • 2016", "Single • 2021",
/// "Video • Artist • 1.2M views", "Album • Artist". Only the artist is a name. The rest says what
/// kind of thing the row is, or gives a year, a length or a count. Those parts were being used as
/// the artist, so a single played from Listen again was searched as "Song", and the add-on and
/// JioSaavn searches missed the song. Every place that reads a credit goes through here.
enum SubtitleCredit {
    /// Words that say what a row is. They are never a person.
    private static let kinds: Set<String> = [
        "song", "songs", "video", "videos", "album", "albums", "single", "ep", "playlist",
        "artist", "mixtape", "podcast", "episode", "profile", "show", "mix", "radio", "station",
        "official music video", "live performance",
    ]

    /// YouTube Music separates parts with a bullet or a middle dot; some rows use a bar.
    private static let separators = CharacterSet(charactersIn: "•·|")

    /// Each non-empty part, in order.
    static func parts(_ text: String) -> [String] {
        text.components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// True for a part that names a kind, a year, a length or a count, rather than a person.
    static func isNotName(_ part: String) -> Bool {
        let lowered = part.lowercased()
        if kinds.contains(lowered) { return true }
        // A year: four digits.
        if part.count == 4, Int(part) != nil { return true }
        // A length: 3:45 or 1:02:10.
        if part.contains(":"), part.allSatisfy({ $0.isNumber || $0 == ":" }) { return true }
        // A count: "1.2M views", "340 plays", "12 songs".
        if lowered.range(of: #"^[\d.,]+\s*[kmb]?\s*(views|plays|songs|subscribers|listeners)$"#,
                         options: .regularExpression) != nil {
            return true
        }
        return false
    }

    /// The names in a subtitle, joined the way several artists are written. Empty when the
    /// subtitle names nobody, which is better than naming the kind of row.
    static func names(in text: String) -> String {
        parts(text).filter { !isNotName($0) }.joined(separator: " · ")
    }
}
