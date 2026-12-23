import SwiftUI

/// A line that moves instead of truncating.
///
/// Every music app this one is measured against scrolls a title that does not fit: the point
/// of the row is that the whole record can be read, not that the row stays still. A `Text`
/// with `.lineLimit(1)` solves the same problem by hiding the end of the title, which is why
/// "Song Title (Extended Vocal Mi…" was what the player showed.
///
/// It **continues** rather than rewinding. The first version scrolled right, then back to the
/// left again — a line paced like a shuttle, which the owner read as the text rewinding. Here
/// the line is drawn twice with a gap between the copies and the pair travels left for ever:
/// as one copy leaves, the other's beginning arrives from the right edge. The offset wraps at
/// exactly `width + gap`, the point where the second copy sits precisely where the first one
/// started, so the wrap is invisible and the movement never changes direction.
///
/// The movement is computed from the clock rather than left to `withAnimation`, for the same
/// reason the colour field is: the player redraws five times a second, and a repeating
/// implicit animation is cancelled by the next redraw. Sixty frames a second rather than
/// thirty, because a marquee is the one thing on the screen whose whole job is to look smooth —
/// and the travel is eased at both ends, with a rest at each end long enough to read the line.
struct Marquee<Content: View>: View {
    /// Points per second, at the middle of the travel. The ends are eased, so a line leaves
    /// and arrives instead of starting and stopping dead.
    var speed: Double = 26
    /// Seconds held with the beginning of the line at the left edge, so it can be read.
    var pause: Double = 1.8
    /// Seconds held at the far end before the copies swap. The owner's note: when it stops,
    /// wait long enough to read the whole of it — the swap itself is invisible, so what a
    /// reader sees is the line stopping, resting, and setting off again.
    var rest: Double = 1.2
    /// The blank between the end of the line and its own beginning.
    var gap: CGFloat = 56
    /// Changes when the line is a different line: the scroll starts again from the left.
    var resetID: String = ""
    /// When the line fits, centre it instead of leaving it at the leading edge. A title in a
    /// bar is centred whether or not it moves.
    var centred: Bool = false
    /// A title that is cut with "…" until it is pressed, then runs once through and goes back to
    /// the "…". Used where the line is a title the reader may want to finish, not a bar that
    /// is always moving.
    var tapToScroll: Bool = false
    /// The content, already at its natural width — `.fixedSize()` is applied here.
    /// Declared last so a trailing closure reaches it.
    @ViewBuilder var content: () -> Content

    @State private var contentWidth: CGFloat = 0
    @State private var start = Date()
    @State private var playing = false

    var body: some View {
        GeometryReader { geo in
            let available = max(1, geo.size.width)
            let travel = contentWidth + gap

            // The alignment applies to the fitting line only. Centring the whole stack
            // also centred the scrolling copy, which pushed both ends out of view.
            ZStack(alignment: .leading) {
                if tapToScroll && !playing && contentWidth > available + 0.5 {
                    // Idle: the title is cut with "…". The measuring copy is hidden, so the
                    // width is known without drawing it.
                    line.hidden()
                    content()
                        .multilineTextAlignment(centred ? .center : .leading)
                        .frame(maxWidth: .infinity, alignment: centred ? .center : .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { playOnce(travel: travel) }
                } else if contentWidth <= available + 0.5 {
                    line
                        .frame(maxWidth: .infinity, alignment: centred ? .center : .leading)
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                        HStack(spacing: gap) {
                            line
                            // The same content, off the accessibility tree: one line is read
                            // aloud once, however many copies are drawn.
                            line.accessibilityHidden(true)
                        }
                        .fixedSize()
                        .offset(
                            x: -Marquee.offset(
                                time: timeline.date.timeIntervalSince(start),
                                travel: travel,
                                speed: speed,
                                pause: pause,
                                rest: rest
                            )
                        )
                    }
                }
            }
            .frame(width: available, height: geo.size.height, alignment: .leading)
            .clipped()
            .onPreferenceChange(MarqueeWidthKey.self) { contentWidth = $0 }
        }
        .onChange(of: resetID) { _ in
            start = Date()
            playing = false
        }
    }

    /// One full pass of the line, then back to the cut title. The stop is timed from the same
    /// numbers the scroll uses, so the line is at rest at its start when it returns.
    private func playOnce(travel: CGFloat) {
        start = Date()
        playing = true
        let moving = Double(travel) / speed
        let cycle = pause + moving + max(0, rest)
        DispatchQueue.main.asyncAfter(deadline: .now() + cycle) {
            playing = false
        }
    }

    /// One copy of the content, measured. Nothing is duplicated for measurement: the copy that
    /// scrolls is also the copy that is measured, so a row full of links is not laid out twice
    /// for nothing.
    private var line: some View {
        content()
            .fixedSize()
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: MarqueeWidthKey.self, value: proxy.size.width)
                }
            )
    }

    /// Hold, travel, hold, and let the second copy take over where the first one began.
    ///
    /// The travel is a smoothstep, `t²(3-2t)`, rather than a straight line: constant speed
    /// means the line starts at full pace out of a standstill and stops dead at the other end,
    /// which is what the owner read as jerky. This leaves from nothing, reaches the middle at
    /// `speed`, and arrives at nothing — the same curve a scroll view uses.
    ///
    /// The jump back is invisible on purpose: it happens at exactly the width of the line plus
    /// the gap, where the second copy is standing on the first one's starting mark.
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
        let cycle = pause + moving + max(0, rest)
        let t = time.truncatingRemainder(dividingBy: cycle)
        if t < pause { return 0 }
        if t >= pause + moving { return travel }
        let raw = (t - pause) / moving
        let eased = raw * raw * (3 - 2 * raw)
        return travel * CGFloat(eased)
    }
}

private struct MarqueeWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
