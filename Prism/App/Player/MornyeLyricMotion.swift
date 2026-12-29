import SwiftUI
import Perception

// The Mornye lyric style. The numbers and the word-lift and instrumental-dot maths are copied from
// Mornye's lyrics view (LGPL-3.0, zarzet): `lyrics_view` line emphasis, focus scale, blur by distance,
// dimming, `syncedLyricSegmentLift`, and `LyricGapIndicator`. Flutter's machinery (cached blur
// snapshots, the custom list geometry, the horizontal line scroller) is not carried over, because
// SwiftUI does not need it.
enum MornyeLyricMotion {
    /// Backing vocal size, as a share of the lead line size (Mornye uses 0.68).
    static let backingScale: Double = 0.68

    /// Inactive lines sit at this share of the ink.
    static let dimmed: Double = 0.48
    /// Inactive lines are a little smaller than the sung line.
    static let inactiveScale: CGFloat = 0.96

    /// Mornye's ease-out cubic, over its 420 ms line emphasis.
    static func easeOut(_ seconds: Double = 0.42) -> Animation {
        .timingCurve(0.33, 1, 0.68, 1, duration: seconds)
    }

    /// The list scroll to a new line: 550 ms, starts from rest and settles without overshoot.
    /// Approximates Mornye's two-spring curve with a cubic.
    static let scroll: Animation = .timingCurve(0.22, 0.6, 0.36, 1, duration: 0.55)

    /// A line's own spring, delayed by its distance from the sung line (Mornye's stagger, 35 ms a row,
    /// up to six rows). The spring is Mornye's: stiffness 121, damping ratio 0.85.
    static func wave(_ distance: Int, reduce: Bool) -> Animation? {
        guard !reduce else { return nil }
        let rows = Double(min(max(distance, 1), 6))
        return .spring(response: 0.571, dampingFraction: 0.85).delay(0.035 * rows)
    }

    /// Blur for a line away from the sung one. Mornye's sigmas at strength 1: 2.4 next to the sung
    /// line, 3.6 two away, 4.8 further, and 4.8 for every line when nothing is sung.
    static func blur(distance: Int, focused: Bool) -> CGFloat {
        guard focused else { return 4.8 }
        switch distance {
        case 0, 1: return 2.4
        case 2: return 3.6
        default: return 4.8
        }
    }

    /// The word lift in points for a font size: Mornye's `fontSize * 0.05`, clamped to 0...2.
    static func liftPoints(size: CGFloat) -> CGFloat {
        min(max(size * 0.05, 0), 2)
    }

    /// How far a word has risen, in lift units, from its timing. Words start to rise 180 ms before
    /// they are sung, and a word held for over a second rises further while it is held, then settles.
    static func lift(elapsedMs: Double, durationMs: Double) -> Double {
        func ease(_ value: Double) -> Double {
            let t = min(max(value, 0), 1)
            return t * t * (3 - 2 * t)
        }
        let normal = ease((elapsedMs + 180) / 720)
        let held = min(max((durationMs - 1000) / 1500, 0), 1)
        guard held > 0 else { return normal }
        let rise = ease((elapsedMs - 400) / min(1200, (durationMs - 400) * 0.6))
        let settle = ease((durationMs - elapsedMs) / 600)
        return normal + 1.3 * held * rise * settle
    }

    static func wordLift(_ word: LyricWord, now: TimeInterval, size: CGFloat) -> CGFloat {
        let duration = (word.end - word.start) * 1000
        guard duration > 0 else { return 0 }
        let elapsed = (now - word.start) * 1000
        return liftPoints(size: size) * CGFloat(lift(elapsedMs: elapsed, durationMs: duration))
    }
}

/// A word-timed line with the Mornye lift. Each word rises as it is sung, and the sung part is filled
/// in the strong colour, as the sweep does. Both layers share one layout, so the fill lines up.
struct MornyeSungLine: View {
    let line: LyricLine
    let size: CGFloat
    let base: Color
    let fill: Color

    @ObservedObject private var clock = PlaybackClock.shared
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared

    var body: some View {
        WithPerceptionTracking {
            let now = player.currentTime
            let progress = LyricsPanelView.sweepProgress(lines: [line], index: 0, now: now)
            Self.composed(line, now: now, size: size, color: base)
                .overlay(
                    Self.composed(line, now: now, size: size, color: fill)
                        .mask(LinearGradient(stops: Self.stops(progress), startPoint: .leading, endPoint: .trailing))
                )
    
        }
    }

    /// The words as one text, each raised by its own lift.
    static func composed(_ line: LyricLine, now: TimeInterval, size: CGFloat, color: Color) -> Text {
        var text = Text("")
        for (index, word) in line.words.enumerated() {
            let piece = word.text.trimmingCharacters(in: .whitespaces)
            if index > 0 { text = text + Text(" ").foregroundColor(color) }
            text = text + Text(piece)
                .foregroundColor(color)
                .baselineOffset(MornyeLyricMotion.wordLift(word, now: now, size: size))
        }
        return text
    }

    /// Solid up to the sung edge, clear past it, feathered as the sweep is.
    private static func stops(_ progress: CGFloat) -> [Gradient.Stop] {
        let feather: CGFloat = 0.12
        let edge = min(max(progress, 0), 1) * (1 + feather)
        let solidUntil = min(max(edge - feather, 0), 1)
        let clearFrom = min(max(edge, 0), 1)
        return [
            Gradient.Stop(color: .black, location: 0),
            Gradient.Stop(color: .black, location: solidUntil),
            Gradient.Stop(color: .clear, location: clearFrom),
            Gradient.Stop(color: .clear, location: 1),
        ]
    }
}

/// Three dots for an instrumental break. They fill with the break's progress, and while the song plays
/// they breathe on Mornye's 3.6 s cycle (scale 1 + 0.24 sin²).
struct MornyeGapDots: View {
    let start: TimeInterval
    let end: TimeInterval
    let color: Color
    let reduceMotion: Bool

    @ObservedObject private var clock = PlaybackClock.shared
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared

    var body: some View {
        WithPerceptionTracking {
            let now = player.currentTime
            let span = max(end - start, 0.001)
            let progress = min(max((now - start) / span, 0), 1)
            let breathing = player.isPlaying && !reduceMotion

            TimelineView(.animation(paused: !breathing)) { context in
                let cycle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3.6) / 3.6
                let sine = sin(Double.pi * cycle)
                let scale = breathing ? CGFloat(1 + 0.24 * sine * sine) : 1
                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { index in
                        let fill = min(max(progress * 3 - Double(index), 0), 1)
                        Circle()
                            .fill(color.opacity(0.25 + 0.75 * fill))
                            .frame(width: 10, height: 10)
                            .scaleEffect(scale)
                    }
                }
            }
            .accessibilityLabel("Instrumental")
            .accessibilityValue("\(Int(progress * 100)) per cent")
    
        }
    }
}
