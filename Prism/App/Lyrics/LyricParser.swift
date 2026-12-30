import Foundation

/// One line of lyrics. Carried over from the previous app and kept free of any
/// UI or player dependency, so the tricky parsing logic stays unit-testable and
/// the test bundle can compile this file straight in.
struct LyricLine: Identifiable, Equatable {
    let id = UUID()
    let time: TimeInterval
    let text: String
    /// False for plain (untimed) lyrics: never highlighted, never seeks.
    var isTimed: Bool = true
    /// Word timings, when the source has them (word-synced TTML). Empty for line-synced lyrics.
    /// When present, the sung fill follows these instead of guessing from the next line.
    var words: [LyricWord] = []
    /// Backing vocals (`[bg:...]` lines) that belong to this line. Only the Mornye style shows
    /// them, under the lead line, once it is sung. Other styles never draw them.
    var backing: [String] = []
    /// When the line stops, if the source says so (word-synced TTML). Line-synced LRC has no end.
    var end: TimeInterval? = nil
}

/// One sung word with its own start and end, in seconds.
struct LyricWord: Equatable {
    let start: TimeInterval
    let end: TimeInterval
    let text: String
}

/// Pure lyric-format helpers. Kept free of UIKit/player dependencies so the
/// tricky parsing and timing logic can be unit tested.
enum LyricParser {

    /// Parses LRC text into lyric lines sorted by time.
    ///
    /// Handles multiple timestamps per line (`[00:10.00][00:40.00]Chorus`),
    /// comma decimal separators (`[00:03,50]`), and skips metadata tags
    /// (`[ar:...]`, `[ti:...]`). Timed lines with no text are kept as instrumental breaks.
    static func parseLRC(_ lrc: String) -> Array<LyricLine> {
        var out = Array<LyricLine>()
        var leadIndices = Array<Int>()
        for raw in lrc.components(separatedBy: .newlines) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased().hasPrefix("[bg:") {
                // Backing vocals: attach to the lead line above instead of showing as a line.
                if let close = trimmed.lastIndex(of: "]") {
                    let inner = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 4)..<close]
                    let backing = stripWordTimes(inner.trimmingCharacters(in: .whitespacesAndNewlines))
                    if !backing.isEmpty {
                        for i in leadIndices { out[i].backing.append(backing) }
                    }
                }
                continue
            }
            var rest = Substring(raw)
            var times = Array<TimeInterval>()
            while rest.first == "[" {
                guard let close = rest.firstIndex(of: "]") else { break }
                let tag = String(rest[rest.index(after: rest.startIndex)..<close])
                guard let time = timestamp(tag) else { break }
                times.append(time)
                rest = rest[rest.index(after: close)...]
            }
            guard !times.isEmpty else { continue }
            // An empty line is an instrumental break: it is kept so the panel can show dots.
            let body = rest.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = stripWordTimes(body)
            let words = wordSpans(body)
            leadIndices = []
            for time in times {
                leadIndices.append(out.count)
                out.append(LyricLine(time: time, text: text, words: words))
            }
        }
        // Stable by time: lines that start together keep the order they had in the file.
        let sorted = out.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
        return attachSameTimeLines(closeWords(sorted))
    }

    /// Word timings from enhanced LRC (`<mm:ss.xx>word`). A word runs to the next tag. Empty for a line
    /// with no word tags, so plain LRC is unchanged. The last word's end is set by `closeWords`.
    static func wordSpans(_ text: String) -> [LyricWord] {
        var pieces: [(time: TimeInterval?, text: String)] = [(nil, "")]
        var inTag = false
        var tag = ""
        for character in text {
            if inTag {
                if character == ">" {
                    inTag = false
                    if let time = timestamp(tag) {
                        pieces.append((time, ""))
                    } else {
                        pieces[pieces.count - 1].text += "<" + tag + ">"
                    }
                } else {
                    tag.append(character)
                }
            } else if character == "<" {
                inTag = true
                tag = ""
            } else {
                pieces[pieces.count - 1].text.append(character)
            }
        }
        if inTag { pieces[pieces.count - 1].text += "<" + tag }
        let timed: [(start: TimeInterval, text: String)] = pieces.compactMap { piece -> (start: TimeInterval, text: String)? in
            guard let time = piece.time else { return nil }
            let trimmed = piece.text.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? nil : (start: time, text: trimmed)
        }
        return timed.enumerated().map { index, word in
            let end = index + 1 < timed.count ? timed[index + 1].start : word.start
            return LyricWord(start: word.start, end: end, text: word.text)
        }
    }

    /// Ends the last word of each word-timed line at the next line's start, and at most three seconds on.
    static func closeWords(_ lines: [LyricLine]) -> [LyricLine] {
        lines.enumerated().map { index, line in
            guard let last = line.words.last else { return line }
            let next = lines.dropFirst(index + 1).first { $0.time > line.time }?.time
            let end = min(next ?? last.start + 2, last.start + 3)
            var words = line.words
            words[words.count - 1] = LyricWord(start: last.start, end: max(end, last.start + 0.2), text: last.text)
            return LyricLine(time: line.time, text: line.text, isTimed: line.isTimed, words: words,
                             backing: line.backing, end: line.end)
        }
    }

    /// A line that starts at the same time as the line before it is an ad-lib of that line: it is
    /// attached as backing and not shown as a line of its own. The first line at a time is the lead.
    /// A line that ends at the same time as the line before it is an ad-lib of that line, the same as
    /// a line that starts together with it. Only lines that carry an end time are compared.
    static func attachSameEndLines(_ sorted: [LyricLine]) -> [LyricLine] {
        var result: [LyricLine] = []
        for line in sorted {
            if let lead = result.last, let leadEnd = lead.end, let end = line.end,
               abs(leadEnd - end) < 0.01, !lead.text.isEmpty, !line.text.isEmpty {
                result[result.count - 1].backing.append(line.text)
            } else {
                result.append(line)
            }
        }
        return result
    }

    /// Instrumental breaks (empty text) are never attached.
    static func attachSameTimeLines(_ sorted: [LyricLine]) -> [LyricLine] {
        var result: [LyricLine] = []
        for line in sorted {
            if let lead = result.last, lead.time == line.time, !lead.text.isEmpty, !line.text.isEmpty {
                result[result.count - 1].backing.append(line.text)
            } else {
                result.append(line)
            }
        }
        return result
    }

    /// Removes word-timing tags (`<mm:ss.xx>`) from a line of enhanced LRC. The line keeps its own
    /// time and its words; the per-word tags are dropped, so they never show up as text.
    static func stripWordTimes(_ text: String) -> String {
        var out = ""
        var inTag = false
        var tag = ""
        for character in text {
            if inTag {
                if character == ">" {
                    inTag = false
                    if timestamp(tag) == nil { out += "<" + tag + ">" }
                } else {
                    tag.append(character)
                }
            } else if character == "<" {
                inTag = true
                tag = ""
            } else {
                out.append(character)
            }
        }
        if inTag { out += "<" + tag }
        return out.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Converts plain (untimed) lyrics into lines that are never highlighted
    /// and never seek when tapped.
    static func plainLines(_ plain: String) -> Array<LyricLine> {
        let text = looksLikeTTML(plain) ? stripMarkup(unescapedMarkup(plain)) : plain
        return text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { LyricLine(time: 0, text: $0, isTimed: false) }
    }

    /// Music notes and nothing else (`♪`, `♫ ♫`, `♬`): what a source writes where a song has no words.
    static func isMusicMarkOnly(_ text: String) -> Bool {
        let marks: Set<Character> = ["♪", "♫", "♬", "♩"]
        let visible = text.filter { !$0.isWhitespace }
        return !visible.isEmpty && visible.allSatisfy { marks.contains($0) }
    }

    /// TTML by content: a `<tt` root, an XML declaration, or a `<span`.
    static func looksLikeTTML(_ text: String) -> Bool {
        ["<tt", "<?xml", "<span"].contains { text.range(of: $0, options: .caseInsensitive) != nil }
    }

    /// Markup that was escaped as text (`&lt;tt xmlns=...&gt;`), decoded back to tags.
    static func unescapedMarkup(_ text: String) -> String {
        guard text.contains("&lt;") || text.contains("&gt;") else { return text }
        return text
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    /// What is left of a markup file once its tags are gone. The `<head>` (metadata and styling) is
    /// dropped entirely. Each paragraph and line break ends a line, and each span ends a word.
    static func stripMarkup(_ markup: String) -> String {
        var body = markup
        if let open = body.range(of: "<head", options: .caseInsensitive),
           let close = body.range(of: "</head>", options: .caseInsensitive, range: open.lowerBound..<body.endIndex) {
            body.removeSubrange(open.lowerBound..<close.upperBound)
        }
        var out = ""
        var inTag = false
        var tag = ""
        for character in body {
            if inTag {
                if character == ">" {
                    inTag = false
                    let name = tag.lowercased()
                    if name.hasPrefix("/p") || name.hasPrefix("br") {
                        out.append("\n")
                    } else if name.hasPrefix("/span") {
                        out.append(" ")
                    }
                } else {
                    tag.append(character)
                }
            } else if character == "<" {
                inTag = true
                tag = ""
            } else {
                out.append(character)
            }
        }
        return out
    }

    /// Index of the active lyric line at `time`, or nil (e.g. before the
    /// first line, or for untimed plain lyrics).
    static func activeIndex(lyrics: Array<LyricLine>, time: TimeInterval) -> Int? {
        var match: Int? = nil
        for (i, line) in lyrics.enumerated() {
            if !line.isTimed { continue }
            if time >= line.time { match = i } else { break }
        }
        return match
    }

    /// Parses an LRC timestamp tag (`mm:ss`, `mm:ss.xx`, `mm:ss,xx`).
    static func timestamp(_ tag: String) -> TimeInterval? {
        let parts = tag.split(separator: ":")
        guard parts.count == 2, let minutes = Double(String(parts[0])) else { return nil }
        let secondsPart = String(parts[1]).replacingOccurrences(of: ",", with: ".")
        guard let seconds = Double(secondsPart) else { return nil }
        guard minutes >= 0, seconds >= 0 else { return nil }
        return minutes * 60 + seconds
    }

    /// Strips common suffixes so lyric lookup matches more reliably, e.g.
    /// "Song (feat. Someone)" / "Song (ft. Someone)" / "Song [Remix]" → "Song".
    static func cleanedTitle(_ title: String) -> String {
        var clean = title
        if let r = clean.range(of: " (feat.", options: .caseInsensitive) { clean = String(clean[..<r.lowerBound]) }
        if let r = clean.range(of: " (ft.", options: .caseInsensitive) { clean = String(clean[..<r.lowerBound]) }
        if let r = clean.range(of: " [", options: .caseInsensitive) { clean = String(clean[..<r.lowerBound]) }
        return clean.trimmingCharacters(in: .whitespaces)
    }
}
