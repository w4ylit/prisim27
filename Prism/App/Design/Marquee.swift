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
/// thirty, because a marquee is the one thing on the screen whose whole job is to look smooth.
struct Marquee<Content: View>: View {
    /// Points per second. Constant: a line that eases in and out reads as stuttering.
    var speed: Double = 30
    /// Seconds held with the beginning of the line at the left edge, so it can be read.
    var pause: Double = 1.6
    /// The blank between the end of the line and its own beginning.
    var gap: CGFloat = 56
    /// Changes when the line is a different line: the scroll starts again from the left.
    var resetID: String = ""
    /// The content, already at its natural width — `.fixedSize()` is applied here.
    /// Declared last so a trailing closure reaches it.
    @ViewBuilder var content: () -> Content

    @State private var contentWidth: CGFloat = 0
    @State private var start = Date()

    var body: some View {
        GeometryReader { geo in
            let available = max(1, geo.size.width)
            let travel = contentWidth + gap

            ZStack(alignment: .leading) {
                if contentWidth <= available + 0.5 {
                    line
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
                                pause: pause
                            )
                        )
                    }
                }
            }
            .frame(width: available, height: geo.size.height, alignment: .leading)
            .clipped()
            .onPreferenceChange(MarqueeWidthKey.self) { contentWidth = $0 }
        }
        .onChange(of: resetID) { _ in start = Date() }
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

    /// A sawtooth: hold, then travel left, then the next copy takes over where this one began.
    /// The jump back is invisible on purpose — it happens at exactly the width of the line
    /// plus the gap, where the second copy is standing on the first one's starting mark.
    static func offset(time: Double, travel: CGFloat, speed: Double, pause: Double) -> CGFloat {
        guard travel > 0.5, speed > 1 else { return 0 }
        let moving = Double(travel) / speed
        guard moving > 0.05 else { return 0 }
        let cycle = moving + pause
        let t = time.truncatingRemainder(dividingBy: cycle)
        if t < pause { return 0 }
        return travel * CGFloat((t - pause) / moving)
    }
}

private struct MarqueeWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
