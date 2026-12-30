import SwiftUI

// Prism's lyric model in the shape BitChord's lyric panel draws (see Prism/Donor/Lyrics). Times are
// milliseconds, as BitChord's are. Nothing here reads the player or the UI.

/// One sung word, with its span in milliseconds.
struct BCLyricWord: Hashable {
    var startMs: Int
    var endMs: Int
    var text: String
}

/// Which side of the panel a line is sung from. Prism's lines are all `.start`.
enum BCLyricAlignment: String, Hashable {
    case start
    case end
}

/// One line of the panel. `timeMs` is when it starts; a blank `text` is an instrumental stretch.
struct BCLyricLine: Hashable {
    var timeMs: Int
    var text: String
    var words: [BCLyricWord] = []
    var sungUntilMs: Int? = nil
    /// Backing vocals (Prism's `[bg:]` lines) that belong to this line.
    var backing: [String] = []
    var isTimed: Bool = true
    var alignment: BCLyricAlignment = .start

    /// The answering vocal, as a line of its own. It starts with the lead and holds its first backing string.
    var background: BCLyricLine? {
        guard let first = backing.first else { return nil }
        return BCLyricLine(timeMs: timeMs, text: first, words: [], sungUntilMs: nil, backing: [], isTimed: true, alignment: alignment)
    }
}

/// A line's type: the point size and weight the panel draws it at. The panel's text is bold.
struct BCLyricType: Equatable {
    var size: CGFloat
    var weight: Font.Weight

    var font: Font { .system(size: size, weight: weight) }

    static func line(points: CGFloat) -> BCLyricType {
        BCLyricType(size: points, weight: .bold)
    }
}

enum BitChordLyricAdapter {

    /// Converts Prism's lines. Line times, word spans and ends become milliseconds. An untimed line keeps
    /// its time and is not highlighted.
    static func lines(from source: [LyricLine]) -> [BCLyricLine] {
        source.map { line in
            // Parenthetical ad-libs leave the lead and become a backing line, brackets kept (BitChordAdlib).
            let split = BitChordAdlib.split(text: line.text, words: line.words)
            return BCLyricLine(
                timeMs: milliseconds(line.time),
                text: split.text,
                words: split.words.map { word in
                    BCLyricWord(startMs: milliseconds(word.start), endMs: milliseconds(word.end), text: word.text)
                },
                sungUntilMs: line.end.map(milliseconds),
                backing: split.adlibs + line.backing,
                isTimed: line.isTimed
            )
        }
    }

    /// Index of the line being sung at `timeMs`, or nil before the first timed line. The last timed line
    /// whose start has passed is the one sung; an untimed line is never returned.
    static func activeIndex(in lines: [BCLyricLine], at timeMs: Int) -> Int? {
        var active: Int?
        for (index, line) in lines.enumerated() where line.isTimed {
            if line.timeMs <= timeMs { active = index } else { break }
        }
        return active
    }

    private static func milliseconds(_ seconds: TimeInterval) -> Int {
        Int((seconds * 1000).rounded())
    }
}
