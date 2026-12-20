import SwiftUI
import UIKit

/// A graded colour set from one record, so a background has somewhere to move.
///
/// The player's `palette` gives two colours, which is enough for a gradient and not
/// enough for a field: animating between two shades of the same blue reads as a bug.
/// This derives a full set from what the extractor already found — no new dependency,
/// no second pass over the artwork — by taking the lightest colour as the accent and
/// spreading the rest across lightness and warmth.
struct CoverPalette {
    /// Readable accent: light enough to sit on a dark panel.
    let accent: Color
    /// Mid tone, the field's body.
    let primary: Color
    /// Deeper tone, the field's weight at the bottom.
    let deep: Color
    /// A warm counterpoint, so movement is visible rather than a slow fade.
    let warm: Color

    init(_ colors: [Color]) {
        let seeds = colors.isEmpty ? LocalPlayer.fallbackPalette : colors
        let sorted = seeds
            .map { Seed($0) }
            .sorted { $0.luminance > $1.luminance }

        let brightest = sorted.first ?? Seed(Theme.accent)
        let middle = sorted.count > 1 ? sorted[1] : brightest
        let darkest = sorted.last ?? middle

        accent = brightest.lifted(to: 0.74)
        primary = middle.lifted(to: 0.46)
        // Deeper than before on purpose: a field made only of light tones moves
        // without ever changing, which reads as haze rather than as depth.
        deep = darkest.lifted(to: 0.12)
        // The complement of the brightest seed, pulled back: enough difference to
        // see, never enough to fight the artwork's own colour.
        warm = Seed(brightest.warmed(by: 0.35)).lifted(to: 0.48)
    }

    /// The set a drifting field draws with — the two endpoints plus the middle.
    var field: [Color] { [accent, deep, primary, warm] }
}

private struct Seed {
    let color: Color
    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat
    let alpha: CGFloat

    init(_ color: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        self.color = color
        red = r; green = g; blue = b; alpha = a
    }

    var luminance: CGFloat { 0.2126 * red + 0.7152 * green + 0.0722 * blue }

    /// Toward white until it reaches `target`, so a near-black teal still reads as
    /// a button rather than as a disabled one.
    func lifted(to target: CGFloat) -> Color {
        guard luminance < target else { return color }
        let mix = (target - luminance) / max(target, 0.001)
        return Color(
            red: Double(red + (1 - red) * mix),
            green: Double(green + (1 - green) * mix),
            blue: Double(blue + (1 - blue) * mix),
            opacity: Double(alpha)
        )
    }

    /// Rotate the hue toward warmth by blending red in. Cheap, and it survives
    /// artwork that is entirely one colour.
    func warmed(by amount: CGFloat) -> Color {
        Color(
            red: Double(min(1, red + amount * (1 - red))),
            green: Double(green * (1 - amount * 0.25)),
            blue: Double(blue * (1 - amount * 0.5)),
            opacity: Double(alpha)
        )
    }
}
