import SwiftUI

/// A line that moves instead of truncating.
///
/// Every music app this one is measured against scrolls a title that does not fit: the point
/// of the row is that the whole record can be read, not that the row stays still. A `Text`
/// with `.lineLimit(1)` solves the same problem by hiding the end of the title, which is why
/// "Song Title (Extended Vocal Mi…" was what the player showed.
///
/// The movement is computed from the clock rather than left to `withAnimation`, for the same
/// reason the colour field is: the player redraws five times a second, and a repeating
/// implicit animation is cancelled by the next redraw. A paused `TimelineView` costs nothing
/// when the line fits, which is most of the time.
struct Marquee<Content: View>: View {
    /// Points per second.
    var speed: Double = 26
    /// Seconds held at each end, so the start of the line can be read.
    var pause: Double = 1.4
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
            let travel = max(0, contentWidth - available)

            ZStack(alignment: .leading) {
                if travel < 1 {
                    line
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                        line.offset(
                            x: Marquee.shift(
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

    /// One copy of the content, measured. Nothing is duplicated: a hidden measuring copy of
    /// a row full of buttons is two rows of buttons with one of them invisible.
    private var line: some View {
        content()
            .fixedSize()
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: MarqueeWidthKey.self, value: proxy.size.width)
                }
            )
    }

    /// A triangle wave with a hold at each end: left, pause, right, pause, repeat.
    static func shift(time: Double, travel: CGFloat, speed: Double, pause: Double) -> CGFloat {
        guard travel > 0.5, speed > 1 else { return 0 }
        let moving = Double(travel) / speed
        guard moving > 0.05 else { return 0 }
        let cycle = 2 * (moving + pause)
        var t = time.truncatingRemainder(dividingBy: cycle)
        if t < pause { return 0 }
        t -= pause
        if t < moving { return -travel * CGFloat(t / moving) }
        t -= moving
        if t < pause { return -travel }
        t -= pause
        return -travel * CGFloat(1 - min(1, t / moving))
    }
}

private struct MarqueeWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
