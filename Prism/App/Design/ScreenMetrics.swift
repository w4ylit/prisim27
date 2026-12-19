import UIKit

/// The window's safe-area insets, available anywhere.
///
/// The player deliberately draws under the status bar — the artwork gradient
/// wants the whole screen — so it cannot use `GeometryProxy.safeAreaInsets`,
/// which reads zero inside a view that ignores the safe area. On the SE that
/// zero was the bug: the layout measured 568 points of height and put its
/// grab handle at y = 0, directly behind the clock.
///
/// Reading the key window's insets is the one measurement that stays true
/// whether or not the view above has opted out.
enum ScreenMetrics {
    static var safeAreaInsets: UIEdgeInsets {
        let scenes = UIApplication.shared.connectedScenes
        for scene in scenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows where window.isKeyWindow {
                return window.safeAreaInsets
            }
            if let any = windowScene.windows.first {
                return any.safeAreaInsets
            }
        }
        return .zero
    }

    /// Height of the strip at the top that belongs to the system.
    static var topInset: CGFloat { safeAreaInsets.top }

    /// Height of the strip at the bottom (the home indicator, or zero on an SE).
    static var bottomInset: CGFloat { safeAreaInsets.bottom }
}
