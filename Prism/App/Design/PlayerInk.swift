import SwiftUI
// `UIColor` is read below (the luminance of a palette tone), and it is UIKit's type.
// The one file in the app that reaches it through `import SwiftUI` alone works because
// it also imports AVKit, which re-exports UIKit — not something to lean on twice.
import UIKit

/// The three text tones the player draws with, resolved per record.
///
/// A pastel cover has no dark tone to put white type on, and washing the backdrop dark
/// to save the type means painting over the record. The honest answer is to invert: the
/// backdrop keeps the palette, and the ink becomes dark. This is that ink, as an
/// environment value so every view inside the player reads the same one without being
/// handed a parameter through five levels of layout.
struct PlayerInk {
    var primary: Color
    var secondary: Color
    var tertiary: Color
    var isLight: Bool

    static let onDark = PlayerInk(
        primary: Theme.textPrimary,
        secondary: Theme.textSecondary,
        tertiary: Theme.textTertiary,
        isLight: false
    )

    /// Near-black rather than black: pure black on pale colour reads as a hole.
    static let onLight = PlayerInk(
        primary: Color(white: 0.07),
        secondary: Color(white: 0.26),
        tertiary: Color(white: 0.45),
        isLight: true
    )

    /// Chooses the ink the palette can carry.
    ///
    /// Light ink survives anything with a real dark tone. It only fails when the darkest
    /// tone is high — a pastel record — and that is exactly when dark ink is safe.
    static func forPalette(_ colors: [Color]) -> PlayerInk {
        let lum = colors.map(Self.luminance)
        let darkest = lum.min() ?? 0
        return darkest > 0.34 ? .onLight : .onDark
    }

    private static func luminance(_ color: Color) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }
}

private struct PlayerInkKey: EnvironmentKey {
    static let defaultValue = PlayerInk.onDark
}

extension EnvironmentValues {
    var playerInk: PlayerInk {
        get { self[PlayerInkKey.self] }
        set { self[PlayerInkKey.self] = newValue }
    }
}
