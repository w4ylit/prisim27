import SwiftUI
import UIKit

// SwiftUI surface that arrived after iOS 15, expressed as no-op or
// best-effort equivalents so donor code reads unchanged.

extension View {
    /// `onChange(of:_:)` with the two-parameter (old, new) closure is iOS 17+.
    func onValueChange<V: Equatable>(of value: V, _ action: @escaping (V, V) -> Void) -> some View {
        modifier(ValueChangeModifier(value: value, action: action))
    }

    /// Sheets are always opaque on iOS 15 — the donor's translucent card look
    /// degrades to the system sheet.
    func presentationBackgroundCompat() -> some View { self }

    /// `scrollBounceBehavior` is iOS 16.4+.
    func scrollBounceCompat() -> some View { self }

    /// `symbolEffect` is iOS 17+; the donor uses it for play/pause pops.
    func symbolEffectCompat() -> some View { self }

    /// `contentTransition(.numericText())` is iOS 16+.
    func contentTransitionCompat() -> some View { self }

    /// `containerRelativeFrame` is iOS 17+.
    func containerFrameCompat(width: CGFloat? = nil, height: CGFloat? = nil) -> some View {
        frame(width: width, height: height)
    }

    /// `sensoryFeedback` is iOS 17+.
    func hapticCompat(style: UIImpactFeedbackGenerator.FeedbackStyle = .light) -> some View {
        modifier(HapticModifier(style: style))
    }
}

private struct ValueChangeModifier<V: Equatable>: ViewModifier {
    let value: V
    let action: (V, V) -> Void
    @State private var previous: V

    init(value: V, action: @escaping (V, V) -> Void) {
        self.value = value
        self.action = action
        _previous = State(initialValue: value)
    }

    func body(content: Content) -> some View {
        content.onChange(of: value) { new in
            let old = previous
            previous = new
            action(old, new)
        }
    }
}

private struct HapticModifier: ViewModifier {
    let style: UIImpactFeedbackGenerator.FeedbackStyle

    func body(content: Content) -> some View {
        content.onTapGesture { UIImpactFeedbackGenerator(style: style).impactOccurred() }
    }
}

/// The donor's `.spring(duration:bounce:)` and `.smooth` curves (iOS 17+) as
/// explicit iOS 15 springs. Damping is derived the way SwiftUI derives it for
/// a given bounce value, so the feel matches.
extension Animation {
    static func compatibleSpring(duration: Double, bounce: Double = 0) -> Animation {
        let damping = bounce <= 0 ? 1.0 : max(0.35, 1.0 - bounce)
        return .spring(response: duration, dampingFraction: damping)
    }

    /// `.smooth` — a gentle ease with no overshoot.
    static var compatibleSmooth: Animation {
        .timingCurve(0.4, 0.0, 0.2, 1.0, duration: 0.32)
    }
}

extension Text {
    /// Letter spacing. `Text.tracking(_:)` is iOS 16+ and `Text.kerning(_:)` is iOS 16+ as
    /// well, so on iOS 15 the spacing is dropped and the text keeps its font and colour.
    /// Only the uppercase micro-labels lose their extra spacing on iOS 15.
    func letterSpacing(_ value: CGFloat) -> Text {
        if #available(iOS 16.0, *) {
            return self.tracking(value)
        } else {
            return self
        }
    }
}
