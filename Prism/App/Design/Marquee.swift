import SwiftUI

/// A line that is cut to fit and only moves when it is asked to.
///
/// The owner's rule for a title that does not fit:
/// - it stays still, cut with "…" — but never in a hard cut: its end runs into a soft blur a
///   little short of whatever sits beside it (the like button, the artist's controls), so the
///   text seems to dissolve rather than stop;
/// - it runs once, through to its end and back to the start, every `interval` seconds
///   (20 by default);
/// - pressing the line runs it once straight away.
///
/// Used for titles, artist names and album names alike, so the same rule holds everywhere.
///
/// The line is drawn twice while it travels, with a gap between the copies: as one copy
/// leaves, the other's beginning arrives from the right. The offset is computed from the
/// clock rather than left to `withAnimation`, because the player redraws several times a
/// second and a repeating implicit animation would be cancelled by the next redraw. The
/// travel is eased at both ends, so the line leaves and arrives rather than starting and
/// stopping dead.
struct Marquee<Content: View>: View {
    /// Points per second, at the middle of the travel.
    var speed: Double = 26
    /// Seconds held with the beginning of the line at the left edge, so it can be read.
    var pause: Double = 1.8
    /// Seconds held at the far end before the line is back at rest.
    var rest: Double = 1.2
    /// The blank between the end of the line and its own beginning.
    var gap: CGFloat = 56
    /// How often the line runs by itself when it does not fit.
    var interval: TimeInterval = 20
    /// The width of the soft blur at the trailing edge, where the line disappears.
    var fadeWidth: CGFloat = 30
    /// Changes when the line is a different line: it returns to rest and the timer restarts.
    var resetID: String = ""
    /// When the line fits, centre it instead of leaving it at the leading edge.
    var centred: Bool = false
    /// The content, already at its natural width — `.fixedSize()` is applied here.
    /// Declared last so a trailing closure reaches it.
    @ViewBuilder var content: () -> Content

    @State private var contentWidth: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var start = Date()
    @State private var playing = false
    @State private var run = 0

    var body: some View {
        GeometryReader { geo in
            let available = max(1, geo.size.width)
            let overflow = contentWidth > available + 0.5

            ZStack(alignment: .leading) {
                if overflow {
                    // The sharp part stops short of the trailing edge; the blurred part only
                    // exists there. Together they make the line dissolve where it is cut.
                    let masks = Marquee.fadeMasks(available: available, fade: fadeWidth)
                    stage(available: available, overflow: true)
                        .mask(masks.head)
                    stage(available: available, overflow: true)
                        .blur(radius: 3)
                        .mask(masks.tail)
                } else {
                    stage(available: available, overflow: false)
                }
            }
            .frame(width: available, height: geo.size.height, alignment: .leading)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { playOnce() }
            .onPreferenceChange(MarqueeWidthKey.self) { contentWidth = $0 }
            .onAppear { width = available }
            .onChange(of: geo.size.width) { width = $0 }
        }
        .task(id: resetID) {
            // Once every `interval` seconds while the line is cut. `.task(id:)` keeps the loop
            // across redraws, which a `Timer.publish` inside `body` would not.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(max(1, interval) * 1_000_000_000))
                if Task.isCancelled { break }
                playOnce()
            }
        }
        .onChange(of: resetID) { _ in
            start = Date()
            playing = false
        }
    }

    /// The line in its current state: fitting, cut at rest, or moving.
    @ViewBuilder
    private func stage(available: CGFloat, overflow: Bool) -> some View {
        if !overflow {
            // Fits: centred when asked, otherwise at the leading edge.
            line
                .frame(maxWidth: .infinity, alignment: centred ? .center : .leading)
        } else if !playing {
            // Cut at rest. The measuring copy is hidden, so the width is known without drawing it.
            ZStack(alignment: .leading) {
                line.hidden()
                content()
                    .lineLimit(1)
                    .multilineTextAlignment(centred ? .center : .leading)
                    .frame(maxWidth: .infinity, alignment: centred ? .center : .leading)
            }
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                let travel = contentWidth + gap
                let elapsed = timeline.date.timeIntervalSince(start)
                let cycle = Marquee.cycle(travel: travel, speed: speed, pause: pause, rest: rest)
                HStack(spacing: gap) {
                    line
                    // The same content, off the accessibility tree: one line is read aloud once.
                    line.accessibilityHidden(true)
                }
                .fixedSize()
                .offset(x: -(elapsed >= cycle
                    ? travel
                    : Marquee.offset(
                        time: elapsed,
                        travel: travel,
                        speed: speed,
                        pause: pause,
                        rest: rest
                    )))
            }
        }
    }

    /// Runs the line once, from rest back to rest. Ignored while it is already running, and
    /// when the line fits (there is nothing to move).
    private func playOnce() {
        guard width > 0, contentWidth > width + 0.5, !playing else { return }
        run += 1
        let current = run
        start = Date()
        playing = true
        let cycle = Marquee.cycle(travel: contentWidth + gap, speed: speed, pause: pause, rest: rest)
        DispatchQueue.main.asyncAfter(deadline: .now() + cycle) {
            if run == current { playing = false }
        }
    }

    /// One copy of the content, measured. The copy that scrolls is also the copy that is
    /// measured, so nothing is laid out twice for the measurement alone.
    private var line: some View {
        content()
            .fixedSize()
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: MarqueeWidthKey.self, value: proxy.size.width)
                }
            )
    }

    /// The whole run in seconds: the pause, the travel and the rest.
    static func cycle(travel: CGFloat, speed: Double, pause: Double, rest: Double) -> Double {
        let moving = max(0.05, Double(travel) / max(1, speed))
        return pause + moving + max(0, rest)
    }

    /// Where the line is, `time` seconds into one run. Hold, travel, hold; the travel is a
    /// smoothstep, `t²(3-2t)`, so it leaves from nothing and arrives at nothing.
    static func offset(
        time: Double,
        travel: CGFloat,
        speed: Double,
        pause: Double,
        rest: Double
    ) -> CGFloat {
        guard travel > 0.5, speed > 1 else { return 0 }
        let moving = Double(travel) / speed
        guard moving > 0.05 else { return 0 }
        let t = time.truncatingRemainder(dividingBy: pause + moving + max(0, rest))
        if t < pause { return 0 }
        if t >= pause + moving { return travel }
        let raw = (t - pause) / moving
        let eased = raw * raw * (3 - 2 * raw)
        return travel * CGFloat(eased)
    }

    /// The sharp line fades out over the last `fade` points; the blurred line fades in over
    /// the same stretch, peaks in its middle, and is gone at the edge.
    static func fadeMasks(available: CGFloat, fade: CGFloat) -> (head: LinearGradient, tail: LinearGradient) {
        let band: CGFloat = min(max(1, fade), available * 0.5) / available
        let edge: CGFloat = 1 - band
        let head = LinearGradient(
            stops: [
                .init(color: .white, location: 0),
                .init(color: .white, location: edge),
                .init(color: .clear, location: 1),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
        let tail = LinearGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(color: .clear, location: edge),
                .init(color: .white, location: edge + band * 0.5),
                .init(color: .clear, location: 1),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
        return (head, tail)
    }
}

private struct MarqueeWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
