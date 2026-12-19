import SwiftUI
import UIKit

/// The colour the interface takes from the record.
///
/// Not the first colour in the palette, which is whichever one the extractor
/// happened to like — a deep teal or a near-black reads as a disabled button. This
/// picks the **lightest** of the palette and lifts it toward white until it is
/// legible on a dark panel, so a button lit by the art is still obviously a button.
extension LocalPlayer {
    var coverAccent: Color {
        Self.brightest(in: palette) ?? Theme.accent
    }

    static func brightest(in colors: [Color]) -> Color? {
        var best: (luminance: CGFloat, color: Color)?
        for color in colors {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { continue }
            let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
            if best == nil || luminance > best!.luminance {
                best = (luminance, color)
            }
        }
        guard let best else { return nil }

        // Floor at 0.62 luminance: below that, a filled button disappears into the
        // panel, which is the failure the last build shipped.
        let floor: CGFloat = 0.62
        guard best.luminance < floor else { return best.color }

        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 1
        guard UIColor(best.color).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
            return best.color
        }
        // Mix toward white by exactly as much as the colour is short.
        let mix = (floor - best.luminance) / floor
        return Color(
            red: Double(red + (1 - red) * mix),
            green: Double(green + (1 - green) * mix),
            blue: Double(blue + (1 - blue) * mix),
            opacity: Double(alpha)
        )
    }
}
