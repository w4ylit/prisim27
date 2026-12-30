import Foundation

/// Splits parenthetical ad-libs out of a lead line, for every lyric style.
///
/// "I love you (yeah) (oh)" becomes the lead "I love you" and one ad-lib "(yeah, oh)". The brackets
/// stay on the ad-lib, and several groups in one line are joined with commas. The ad-lib is kept as
/// backing for its line, the same as a `[bg:]` line, and each style draws it under the lead.
///
/// A line that is only brackets, or whose brackets do not balance, is left as it is.
enum Adlib {
    /// The lines with their ad-libs split out. A line with none is returned as it was.
    static func separate(_ lines: [LyricLine]) -> [LyricLine] {
        lines.map { line in
            let parts = split(text: line.text, words: line.words)
            guard !parts.adlibs.isEmpty else { return line }
            return LyricLine(
                time: line.time,
                text: parts.text,
                isTimed: line.isTimed,
                words: parts.words,
                backing: parts.adlibs + line.backing,
                end: line.end
            )
        }
    }

    struct Split: Equatable {
        let text: String
        let words: [LyricWord]
        /// Zero or one ad-lib string, with its brackets.
        let adlibs: [String]
    }

    static func split(text: String, words: [LyricWord]) -> Split {
        let unchanged = Split(text: text, words: words, adlibs: [])
        if words.isEmpty {
            return splitText(text) ?? unchanged
        }
        return splitWords(words) ?? unchanged
    }

    // MARK: - Plain text

    private static func splitText(_ text: String) -> Split? {
        var depth = 0
        var main = ""
        var groups: [String] = []
        var current = ""
        for character in text {
            if character == "(" {
                if depth == 0 {
                    current = ""
                } else {
                    current.append(character)
                }
                depth += 1
            } else if character == ")" {
                guard depth > 0 else { return nil }
                depth -= 1
                if depth == 0 {
                    groups.append(current)
                } else {
                    current.append(character)
                }
            } else if depth > 0 {
                current.append(character)
            } else {
                main.append(character)
            }
        }
        guard depth == 0 else { return nil }
        return finish(main: collapse(main), groups: groups.map { collapse($0) })
    }

    // MARK: - Word-timed text

    /// Works on the words, so the sung fill still finds each main word. A word that opens a bracket
    /// starts an ad-lib, and the ad-lib ends at the word that closes it.
    private static func splitWords(_ words: [LyricWord]) -> Split? {
        var depth = 0
        var mainWords: [LyricWord] = []
        var groups: [String] = []
        var current: [String] = []
        for word in words {
            let opens = word.text.filter { $0 == "(" }.count
            let closes = word.text.filter { $0 == ")" }.count
            let inside = depth > 0 || opens > 0
            if inside {
                current.append(word.text)
            } else {
                mainWords.append(word)
            }
            depth += opens - closes
            guard depth >= 0 else { return nil }
            if depth == 0, inside, !current.isEmpty {
                groups.append(current.joined(separator: " "))
                current = []
            }
        }
        guard depth == 0 else { return nil }
        let mainText = collapse(mainWords.map(\.text).joined(separator: " "))
        let cleaned = groups.map { group in
            collapse(group.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: ""))
        }
        guard let split = finish(main: mainText, groups: cleaned) else { return nil }
        return Split(text: split.text, words: mainWords, adlibs: split.adlibs)
    }

    // MARK: - Shared

    private static func finish(main: String, groups: [String]) -> Split? {
        let parts = groups.filter { !$0.isEmpty }
        guard !main.isEmpty, !parts.isEmpty else { return nil }
        return Split(text: main, words: [], adlibs: ["(" + parts.joined(separator: ", ") + ")"])
    }

    private static func collapse(_ string: String) -> String {
        string.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
