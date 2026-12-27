import SwiftUI
import UIKit

/// The Solid background: the same colours the moving backdrop uses, laid as one still gradient and
/// softened with a single blur. There are no circles and nothing moves, so it is drawn once per
/// track and not every frame. The gradient runs past the edges so the blur does not fade them.
struct SolidBackdrop: View {
    let colors: [Color]

    /// Fewer than three colours made a two-tone split. This adds a blend of the two and a hue-shifted
    /// tone of each, so the gradient has more than the two colours to move through.
    static func spread(_ colors: [Color]) -> [Color] {
        guard colors.count < 3, let first = colors.first else { return colors }
        let last = colors.last ?? first
        return colors + [mix(first, last, 0.5), shifted(first, degrees: 35), shifted(last, degrees: -35)]
    }

    private static func rgba(_ color: Color) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b, a)
    }

    private static func mix(_ a: Color, _ b: Color, _ t: CGFloat) -> Color {
        let x = rgba(a), y = rgba(b)
        return Color(red: x.0 + (y.0 - x.0) * t, green: x.1 + (y.1 - x.1) * t, blue: x.2 + (y.2 - x.2) * t)
    }

    private static func shifted(_ color: Color, degrees: CGFloat) -> Color {
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 1
        UIColor(color).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        var hue = (h + degrees / 360).truncatingRemainder(dividingBy: 1)
        if hue < 0 { hue += 1 }
        return Color(UIColor(hue: hue, saturation: min(1, s * 1.1), brightness: v, alpha: 1))
    }

    var body: some View {
        let set = Self.spread(colors.isEmpty ? LocalPlayer.fallbackPalette : colors)
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: set, startPoint: .topLeading, endPoint: .bottomTrailing)
                LinearGradient(
                    colors: Array(set.reversed()),
                    startPoint: .bottomLeading,
                    endPoint: .topTrailing
                )
                .opacity(0.5)
            }
            .frame(width: geo.size.width * 1.4, height: geo.size.height * 1.4)
            .blur(radius: 48)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .drawingGroup()
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
