import SwiftUI
import QuartzCore

// The iOS 15 forms of the SwiftUI calls the lyrics panel makes, and the one section-header rule it
// reads from BitChord's Genius provider. Copied from BitChordKit's BitChordCompat `ViewCompat.swift`
// (GPL-3.0), reduced to the members this port calls. Each has the same effect as the BitChord original.

extension View {
    /// `scrollBounceBehavior(.basedOnSize)` (iOS 16.4); no effect before.
    @ViewBuilder
    func lyricScrollBounceBasedOnSize() -> some View {
        if #available(iOS 16.4, *) {
            scrollBounceBehavior(.basedOnSize)
        } else {
            self
        }
    }

    /// `contentMargins(_:_:for: .scrollContent)` (iOS 17) for the top or bottom edge. Before that,
    /// an empty inset reserves the same room.
    @ViewBuilder
    func lyricContentMargins(_ edges: Edge.Set, _ length: CGFloat) -> some View {
        if #available(iOS 17.0, *) {
            contentMargins(edges, length, for: .scrollContent)
        } else if edges.contains(.bottom) {
            safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: length) }
        } else if edges.contains(.top) {
            safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: length) }
        } else {
            self
        }
    }

    /// Reports a value derived from this view's geometry whenever it changes, as `onGeometryChange`
    /// (iOS 16+) does; read through a preference so it works on iOS 15.
    func lyricOnGeometryChange<T: Equatable>(
        for type: T.Type,
        of transform: @escaping (GeometryProxy) -> T,
        action: @escaping (T) -> Void
    ) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(key: LyricGeometryValueKey<T>.self, value: transform(proxy))
            }
        )
        .onPreferenceChange(LyricGeometryValueKey<T>.self) { value in
            if let value { action(value) }
        }
    }

    /// `onChange(of:initial:_:)` with the (old, new) closure (iOS 17 form).
    func lyricOnChange<Value: Equatable>(
        of value: Value,
        initial: Bool = false,
        _ action: @escaping (_ oldValue: Value, _ newValue: Value) -> Void
    ) -> some View {
        modifier(LyricCompatOnChange(value: value, initial: initial, action: action))
    }

    /// `onChange(of:initial:_:)` with no parameters (iOS 17 form).
    func lyricOnChange<Value: Equatable>(
        of value: Value,
        initial: Bool = false,
        _ action: @escaping () -> Void
    ) -> some View {
        modifier(LyricCompatOnChange(value: value, initial: initial, action: { _, _ in action() }))
    }
}

private struct LyricGeometryValueKey<T: Equatable>: PreferenceKey {
    static var defaultValue: T? { nil }
    static func reduce(value: inout T?, nextValue: () -> T?) {
        if let next = nextValue() { value = next }
    }
}

/// The iOS 15 path of `lyricOnChange`: remembers the last value itself, since `onChange` there has
/// no old value. `initial` runs the action once on appearing, with the value as both old and new.
private struct LyricCompatOnChange<Value: Equatable>: ViewModifier {
    let value: Value
    let initial: Bool
    let action: (Value, Value) -> Void

    @State private var previous: Value?

    func body(content: Content) -> some View {
        content
            .onAppear {
                if previous == nil {
                    previous = value
                    if initial { action(value, value) }
                }
            }
            .onChange(of: value) { new in
                let old = previous ?? new
                previous = new
                action(old, new)
            }
    }
}

extension Animation {
    /// `.smooth(duration:)` (iOS 17); an ease-in-out before that.
    static func lyricSmoothAnimation(duration: Double) -> Animation {
        .easeInOut(duration: duration)
    }
}

/// `withAnimation(_:completion:_:)`: runs `completion` once the animations committed in `body` finish.
/// CATransaction's completion block fires once every animation inside the transaction is done, back to
/// iOS 10, so this stands in for the iOS 17 `withAnimation(_:completionCriteria:_:completion:)`.
@discardableResult
func lyricWithAnimation<Result>(
    _ animation: Animation? = .default,
    completion: @escaping () -> Void,
    _ body: () throws -> Result
) rethrows -> Result {
    CATransaction.begin()
    CATransaction.setCompletionBlock(completion)
    defer { CATransaction.commit() }
    return try withAnimation(animation, body)
}

/// The section-header rule the lyrics panel uses: a line wrapped in square brackets, of a plausible length
/// (BitChord's `GeniusProvider.isSectionHeader`).
func lyricIsSectionHeader(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.hasPrefix("[") && trimmed.hasSuffix("]") && (3...60).contains(trimmed.utf16.count)
}
