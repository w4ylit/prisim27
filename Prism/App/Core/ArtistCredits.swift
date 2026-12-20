import Foundation

/// One credit line, split into the people it names.
///
/// Both catalogues write a collaboration as a single string — "Arijit Singh, Mithoon",
/// "Calvin Harris & Dua Lipa" — and the player drew that whole string as one link, so pressing
/// the second name opened the first artist's page. There was only ever one link. The names are
/// split here so each one is its own button, which is the only version of this where pressing
/// a name takes you to that name.
///
/// Splitting text is guesswork, and two of the guesses are worth stating. **&** is a separator:
/// a duo like "Simon & Garfunkel" is therefore split into two names that each open the wrong
/// page, and a feature like "A & B" opens the right one. Collaborations are far more common in
/// a music library than bands with an ampersand in the name, so the split stays. **/** is *not*
/// a separator, because "AC/DC" is one artist and losing that is worse than missing a link.
enum ArtistCredits {
    /// `,` `;` `&` `×` and the feature verbs. Case-insensitive, so "FEAT." counts.
    private static let separators = "\\s*(?:[,;&]|×|\\bfeat\\.?|\\bft\\.?|\\bfeaturing\\b|\\bwith\\b)\\s*"

    static func names(in credit: String) -> [String] {
        var text = credit.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }

        // YouTube's auto-generated artist channels are named "<artist> - Topic".
        if text.lowercased().hasSuffix(" - topic") {
            text = String(text.dropLast(" - topic".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var marked = text
        if let regex = try? NSRegularExpression(pattern: separators, options: [.caseInsensitive]) {
            let range = NSRange(marked.startIndex..<marked.endIndex, in: marked)
            marked = regex.stringByReplacingMatches(in: marked, options: [], range: range, withTemplate: "\u{1F}")
        }

        let parts = marked
            .components(separatedBy: " x ")
            .flatMap { $0.components(separatedBy: "\u{1F}") }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !parts.isEmpty else { return [credit] }
        return parts
    }

    /// The name an album belongs to, and the name an album lookup should ask for: one artist,
    /// not a collaboration, because the query is what finds the record.
    static func primary(in credit: String) -> String {
        names(in: credit).first ?? credit
    }
}
