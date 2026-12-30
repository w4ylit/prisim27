import Foundation

/// The subscriber count the way the subscribe key shows it: rounded, so "140,782 subscribers"
/// reads "141k" and "2.42M subscribers" reads "2.4M". The monthly listeners line keeps YouTube's
/// own wording and is not passed through here.
enum SubscriberCount {
    /// The words that follow the number in each language the line has come in. They are dropped
    /// first, so what is left is the number.
    private static let nouns = [
        "subscribers", "subscriber", "suscriptores", "suscriptor", "abonnés", "abonnenten",
        "iscritti", "inscritos", "inscrito", "prenumeranter", "abone",
    ]

    /// The rounded count, or the line with its noun dropped when it is not a number this knows.
    static func compact(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        for noun in nouns where lower.hasSuffix(noun) {
            text = String(text.dropLast(noun.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        guard !text.isEmpty else { return nil }

        // The number, then whatever letters follow it as a scale word ("K", "M", "Mio.").
        let numberPart = text.prefix { $0.isNumber || ".,  \u{00A0}\u{202F}".contains($0) }
        let numeric = numberPart.filter { $0.isNumber || $0 == "." || $0 == "," }
        let suffix = String(text.dropFirst(numberPart.count)).lowercased().filter { $0.isLetter }
        guard numeric.contains(where: { $0.isNumber }) else { return text }

        let value: Double
        if suffix.isEmpty {
            // A plain count is a whole number, so separators are only thousands grouping.
            guard let whole = Double(numeric.filter { $0.isNumber }) else { return text }
            value = whole
        } else {
            // With a scale word the separator is a decimal point: "2.42M", "1,2 Mio.".
            guard let number = Double(numeric.replacingOccurrences(of: ",", with: ".")) else { return text }
            switch suffix {
            case "k", "tsd": value = number * 1_000
            case "m", "mio", "mln", "mill": value = number * 1_000_000
            case "b", "bn", "mrd", "mld": value = number * 1_000_000_000
            default: return text
            }
        }
        return format(value)
    }

    /// Whole thousands up to a million; millions to one decimal below ten, whole above that.
    private static func format(_ value: Double) -> String {
        if value < 999_500 {
            if value < 1_000 { return String(Int(value.rounded())) }
            return "\(Int((value / 1_000).rounded()))k"
        }
        if value < 999_500_000 {
            return short(value / 1_000_000) + "M"
        }
        return short(value / 1_000_000_000) + "B"
    }

    private static func short(_ x: Double) -> String {
        if x < 10 {
            let tenths = (x * 10).rounded() / 10
            if tenths == tenths.rounded() { return String(Int(tenths)) }
            return String(format: "%.1f", tenths)
        }
        return String(Int(x.rounded()))
    }
}
