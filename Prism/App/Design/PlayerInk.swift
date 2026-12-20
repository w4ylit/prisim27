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

    /// Chooses the ink the cover can carry.
    ///
    /// The cover's average decides, not its palette. `palette` holds the two most vibrant
    /// colours in the picture, and a pastel sleeve with one dark letter — or a black
    /// sleeve with a neon highlight — has a palette that argues for the wrong ink. The
    /// mean is asked first, the darkest tone only breaks the tie in the middle.
    ///
    /// `force`: 0 auto, 1 dark ink, 2 light ink. Two builds of guessing at this were two
    /// too many; with a switch, one build answers it.
    static func forCover(palette: [Color], mean: CGFloat, force: Int = 0) -> PlayerInk {
        let choice = decide(palette: palette, mean: mean, force: force)

        guard choice.pale else {
            // The inverse of the owner's rule: a dark record keeps its own light tone, so
            // the type belongs to the sleeve rather than to the app's grey.
            return PlayerInk(
                primary: mixed(Theme.textPrimary, with: choice.lightest, by: 0.18),
                secondary: mixed(Theme.textSecondary, with: choice.lightest, by: 0.22),
                tertiary: mixed(Theme.textTertiary, with: choice.lightest, by: 0.26),
                isLight: false
            )
        }

        // "The darkest colour from the palette, toned down" — its hue, not a grey. Three
        // steps of the same tone keep the hierarchy without three unrelated greys.
        return PlayerInk(
            primary: toned(choice.darkest, to: 0.10),
            secondary: toned(choice.darkest, to: 0.30),
            tertiary: toned(choice.darkest, to: 0.50),
            isLight: true
        )
    }

    /// What the choice was made from, as one line. The workbench shows this so a screen
    /// shot can settle which record is which instead of another build being spent on it.
    static func reading(palette: [Color], mean: CGFloat, force: Int = 0) -> String {
        let choice = decide(palette: palette, mean: mean, force: force)
        let meanText = String(format: "%.2f", Double(mean))
        let darkText = String(format: "%.2f", Double(choice.darkestLum))
        return "mean " + meanText + " · darkest " + darkText
            + (choice.pale ? " · light panel" : " · dark panel")
    }

    private static func decide(
        palette: [Color],
        mean: CGFloat,
        force: Int
    ) -> (pale: Bool, darkest: Color, lightest: Color, darkestLum: CGFloat) {
        let colors = palette.isEmpty ? LocalPlayer.fallbackPalette : palette
        let sorted = colors.sorted { luminance($0) < luminance($1) }
        let darkest = sorted.first ?? .black
        let lightest = sorted.last ?? .white
        let darkestLum = luminance(darkest)

        let pale: Bool
        switch force {
        case 1: pale = false
        case 2: pale = true
        default:
            if mean < 0.28 {
                pale = false
            } else if mean > 0.42 {
                pale = true
            } else {
                // Neither end of the range: genuinely ambiguous, so the palette answers.
                pale = darkestLum > 0.34
            }
        }
        return (pale, darkest, lightest, darkestLum)
    }

    /// The colour, scaled until its luminance is `target` — same hue, new weight.
    private static func toned(_ color: Color, to target: CGFloat) -> Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
        guard lum > 0.002 else { return Color(white: Double(target)) }
        let scale = target / lum
        return Color(
            red: Double(min(1, r * scale)),
            green: Double(min(1, g * scale)),
            blue: Double(min(1, b * scale))
        )
    }

    /// `color`, pulled `amount` of the way towards `other`.
    private static func mixed(_ color: Color, with other: Color, by amount: CGFloat) -> Color {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 1
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 1
        UIColor(color).getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        UIColor(other).getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let t = max(0, min(1, amount))
        return Color(
            red: Double(r1 + (r2 - r1) * t),
            green: Double(g1 + (g2 - g1) * t),
            blue: Double(b1 + (b2 - b1) * t)
        )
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
