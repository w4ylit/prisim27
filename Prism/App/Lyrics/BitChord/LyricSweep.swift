import Foundation

// The sweep and rise members of BitChord's `LyricLine` (BitChordKit `Model/LyricLine.swift`, GPL-3.0),
// on the Prism-side `BCLyricLine`. BitChord caches these per line (`LyricLineCache`); this port computes
// them per call. That is simpler, and slower on lines with word timings: the first place to look if the
// panel stutters. The translation source (`timingSource`) is not in the Prism model, so its branch is
// left out.

let lyricRiseMs: Float = 700

func lyricSmooth(_ fraction: Float) -> Float { fraction * fraction * (3 - 2 * fraction) }

extension BCLyricLine {
    var isGap: Bool { text.isEmpty }

    var isWordSynced: Bool { !words.isEmpty }

    /// Where each of `words` sits in `text`, as UTF-16 ranges, walked from the last word's end so a
    /// repeated word lines up with its own occurrence.
    var wordSpans: [Range<Int>] {
        var offset = 0
        return words.map { word in
            let start = text.kIndexOf(word.text, from: offset) ?? offset
            let end = start + word.text.kLength
            offset = end
            return start..<end
        }
    }

    /// Whether anything on this line is off the floor at `positionMs`.
    func isLifted(_ positionMs: Int) -> Bool {
        guard let first = words.first else { return false }
        if positionMs <= first.startMs { return false }
        return Float(positionMs) < Float(words[words.count - 1].endMs) + lyricRiseMs || isGrowing(positionMs)
    }

    /// How far the word covering `positionMs` has lifted, 0…1.
    func wordLift(_ index: Int, _ positionMs: Int) -> Float {
        guard let word = words.kGet(index) else { return 0 }
        let rising = kClamp(Float(positionMs - word.startMs) / lyricRiseMs, 0, 1)
        let falling = kClamp(1 - Float(positionMs - word.endMs) / lyricRiseMs, 0, 1)
        return lyricSmooth(min(rising, falling))
    }

    /// Whether anything told us when the singing stops, rather than only when it starts.
    var hasKnownEnd: Bool { !words.isEmpty || sungUntilMs != nil }

    /// When the last word finishes, or the line's own end, or `timeMs`. The answering vocal counts.
    var endMs: Int {
        let lead = words.last?.endMs ?? sungUntilMs ?? timeMs
        return max(lead, background?.endMs ?? lead)
    }

    /// How far through the line the singing has got, as a fractional UTF-16 index into `text`.
    func revealedChars(_ positionMs: Int) -> Float {
        if words.isEmpty { return positionMs >= timeMs ? Float(text.kLength) : 0 }
        var offset = 0
        for (index, word) in words.enumerated() {
            let start = text.kIndexOf(word.text, from: offset) ?? offset
            let end = start + word.text.kLength
            if positionMs < word.startMs { return Float(start) }
            if positionMs < word.endMs {
                let span = max(word.endMs - word.startMs, 1)
                let through = Float(positionMs - word.startMs) / Float(span)
                return Float(start) + through * Float(word.text.kLength)
            }
            // Past this word: the trailing space fills over the pause before the next one.
            if let next = words.kGet(index + 1), positionMs < next.startMs {
                let gapStart = text.kIndexOf(next.text, from: end) ?? end
                let pause = max(next.startMs - word.endMs, 1)
                let through = Float(positionMs - word.endMs) / Float(pause)
                return Float(end) + through * Float(gapStart - end)
            }
            offset = end
        }
        return Float(text.kLength)
    }

    /// How much of a word's lift is left at `positionMs`: 1 while sung, easing to 0 once past.
    func wordFall(_ index: Int, _ positionMs: Int) -> Float {
        guard let word = words.kGet(index) else { return 0 }
        return lyricSmooth(kClamp(1 - Float(positionMs - word.endMs) / lyricRiseMs, 0, 1))
    }

    /// The words held long enough to be worth animating letter by letter.
    var growingWords: [GrowingWord] {
        words.enumerated().compactMap { index, word in
            word.canGrow ? GrowingWord(index: index, word: word) : nil
        }
    }

    func growingAt(_ index: Int) -> GrowingWord? {
        growingWords.first { $0.index == index }
    }

    /// Whether any word on this line is mid-flight at `positionMs`.
    func isGrowing(_ positionMs: Int) -> Bool {
        growingWords.contains { positionMs >= $0.startMs && positionMs <= $0.restsAtMs }
    }
}
