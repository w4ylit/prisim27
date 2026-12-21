import Foundation

/// One credit line, split into the people it names.
///
/// Both catalogues write a collaboration as a single string — "Arijit Singh, Mithoon",
/// "Calvin Harris & Dua Lipa" — and the player drew that whole string as one link, so pressing
/// the second name opened the first artist's page. There was only ever one link. The names are
/// split here so each one is its own button, which is the only version of this where pressing
/// a name takes you to that name.
///
/// Splitting text is guesswork, and the guesses are worth stating.
///
/// **& divides only when it is followed by a space**, and that is the owner's correction: a bare
/// ampersand is inside names far more often than it is between them — "R&B", "S&P", "D&B" — and
/// splitting those invented artists that do not exist, which turned an artist page into two
/// broken ones. "A & B" still splits, because the space is what a collaboration looks like.
///
/// **/** is *not* a separator, because "AC/DC" is one artist. A duo whose name uses an
/// ampersand ("Simon & Garfunkel") still splits, and that trade is unchanged: collaborations
/// are commoner than ampersand duos.
enum ArtistCredits {
    /// `,` `;` `& ` `×` and the feature verbs. Case-insensitive, so "FEAT." counts.
    private static let separators = "\\s*(?:[,;]|&\\s|×|\\bfeat\\.?|\\bft\\.?|\\bfeaturing\\b|\\bwith\\b)\\s*"

    /// `splitsAmpersand: false` leaves "A & B" as one name, for a caller that knows the string
    /// is a single artist's name rather than a credit line.
    static func names(in credit: String, splitsAmpersand: Bool = true) -> [String] {
        var text = credit.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }

        // YouTube's auto-generated artist channels are named "<artist> - Topic".
        if text.lowercased().hasSuffix(" - topic") {
            text = String(text.dropLast(" - topic".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var marked = text
        let pattern = splitsAmpersand
            ? separators
            : separators.replacingOccurrences(of: "|&\\s", with: "")
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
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
