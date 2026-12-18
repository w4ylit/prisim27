import SwiftUI

/// Horizontally scrolling text for titles that overflow their slot — the
/// AppleMusicStylePlayer marquee adapted for iOS 15. Scrolls only when the
/// text is wider than its container, at a constant speed with a leading
/// gap, ping-ponging so there is never a snap; static when it fits.
struct MarqueeText: View {
    let text: String
    var font: Font = .system(size: 14, weight: .semibold)
    var color: Color = .primary
    /// Fixed height of the marquee band (GeometryReader would otherwise
    /// greedily expand inside stacks).
    var height: CGFloat = 18
    var speed: Double = 55 // points per second

    @State private var textWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var sweeping = false

    private var overflow: CGFloat { max(0, textWidth - containerWidth) }

    var body: some View {
        GeometryReader { geo in
            Text(text)
                .font(font)
                .foregroundColor(color)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .background(
                    GeometryReader { inner in
                        Color.clear.preference(key: MarqueeWidthKey.self, value: inner.size.width)
                    }
                )
                .offset(x: sweeping ? -(overflow + 24) : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onPreferenceChange(MarqueeWidthKey.self) { width in
                    textWidth = width
                    restart(container: geo.size.width)
                }
                .onAppear {
                    containerWidth = geo.size.width
                    restart(container: geo.size.width)
                }
        }
        .frame(height: height)
        .clipped()
    }

    private func restart(container: CGFloat) {
        containerWidth = container
        guard textWidth > 0, overflow > 4 else {
            if sweeping {
                withAnimation(.linear(duration: 0.2)) { sweeping = false }
            }
            return
        }
        guard !sweeping else { return }
        let duration = Double(overflow + 24) / speed
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            guard overflow > 4 else { return }
            withAnimation(.linear(duration: duration).repeatForever(autoreverses: true)) {
                sweeping = true
            }
        }
    }
}

private struct MarqueeWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Press feedback in the AppleMusicStylePlayer spirit: a slight scale with
/// a translucent circle flashing behind the icon while held.
struct PressableIconButtonStyle: ButtonStyle {
    var pressedBackground: Color = Color.white.opacity(0.18)

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .background(
                Circle()
                    .fill(pressedBackground)
                    .opacity(configuration.isPressed ? 1 : 0)
            )
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
