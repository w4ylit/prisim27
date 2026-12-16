import SwiftUI
import UIKit

/// The three Now Playing background treatments, selectable in Settings.
enum PlayerBackgroundStyle: String, CaseIterable, Identifiable {
    case blurred
    case fluid
    case tonal

    var id: String { rawValue }

    var label: String {
        switch self {
        case .blurred: return "Blurred Artwork"
        case .fluid: return "Fluid Gradient"
        case .tonal: return "Tonal Color"
        }
    }
}

extension UIColor {
    /// Rotates the hue while keeping saturation/brightness (used to derive
    /// companion colors from one artwork color).
    func hueShifted(by delta: CGFloat) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return self }
        var shifted = (h + delta).truncatingRemainder(dividingBy: 1.0)
        if shifted < 0 { shifted += 1.0 }
        return UIColor(hue: shifted, saturation: s, brightness: b, alpha: a)
    }

    /// Mixes the color toward black by `amount` (0...1) so artwork-derived
    /// backgrounds stay dark enough for white text.
    func darkened(by amount: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getRed(&r, green: &g, blue: &b, alpha: &a) else { return self }
        let t = max(0, min(1, amount))
        return UIColor(red: r * (1 - t), green: g * (1 - t), blue: b * (1 - t), alpha: a)
    }
}

/// Full-screen background for the Now Playing screen. All three styles are
/// laid out relative to the screen (4-inch iPhone SE first) and read the
/// current artwork — average color for tonal, a extracted palette for the
/// fluid style.
struct PlayerBackground: View {
    let style: PlayerBackgroundStyle
    let amoled: Bool
    let artwork: UIImage?
    /// Tiny (~80pt) copy of the artwork — the blurred style renders from
    /// this, which is visually identical after the blur but costs a fraction
    /// of the raster time (the difference between a hitch and 60fps on SE).
    let blurArtwork: UIImage?
    let average: UIColor?
    let palette: Array<UIColor>
    /// Extra darkening while the lyrics view is open, for readability.
    let dimmed: Bool

    @State private var drift = false

    private var baseColor: Color {
        amoled ? .black : Color(red: 0.05, green: 0.05, blue: 0.07)
    }

    private var tint: UIColor {
        average ?? UIColor(red: 0.32, green: 0.15, blue: 0.22, alpha: 1)
    }

    var body: some View {
        ZStack {
            baseColor.ignoresSafeArea()

            switch style {
            case .blurred:
                blurredLayer
            case .fluid:
                fluidLayer
            case .tonal:
                tonalLayer
            }

            // Legibility scrim over every style; stronger behind lyrics.
            LinearGradient(
                colors: [.black.opacity(0.08), .black.opacity(dimmed ? 0.62 : 0.38)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
    }

    // MARK: - Blurred artwork

    private var blurredLayer: some View {
        Group {
            if let img = blurArtwork ?? artwork {
                GeometryReader { geo in
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .blur(radius: geo.size.width < 360 ? 55 : 70)
                        .opacity(0.62)
                }
                .ignoresSafeArea()
            }
        }
    }

    // MARK: - Fluid gradient (palette-driven, AMLL-style flow)

    /// The fluid style blends several dominant artwork colors in large,
    /// soft-edged blobs drifting along slow, phase-shifted paths — sized
    /// relative to the screen so a 4-inch SE gets the same composition as
    /// a large phone.
    private var fluidLayer: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let colors = fluidColors

            ZStack {
                blob(colors[0], diameter: w * 1.25,
                     from: CGPoint(x: w * 0.10, y: h * 0.15),
                     to: CGPoint(x: w * 0.62, y: h * 0.34), duration: 10, delay: 0)
                blob(colors[1 % colors.count], diameter: w * 1.05,
                     from: CGPoint(x: w * 0.78, y: h * 0.42),
                     to: CGPoint(x: w * 0.24, y: h * 0.62), duration: 12, delay: 1.2)
                blob(colors[2 % colors.count], diameter: w * 0.95,
                     from: CGPoint(x: w * 0.28, y: h * 0.76),
                     to: CGPoint(x: w * 0.72, y: h * 0.86), duration: 9, delay: 0.6)
                blob(colors[3 % colors.count], diameter: w * 0.85,
                     from: CGPoint(x: w * 0.82, y: h * 0.08),
                     to: CGPoint(x: w * 0.38, y: h * 0.50), duration: 13, delay: 2.0)
                blob(colors[0].hueShifted(by: 0.05), diameter: w * 1.1,
                     from: CGPoint(x: w * 0.50, y: h * 0.96),
                     to: CGPoint(x: w * 0.14, y: h * 0.70), duration: 11, delay: 1.6)
            }
            .frame(width: w, height: h)
            // Slight saturation lift keeps the blended colors from going
            // muddy; a uniform blur marries the layers into one flow.
            .saturation(1.18)
            .blur(radius: w < 360 ? 34 : 40)
            .onAppear { drift = true }
        }
        .ignoresSafeArea()
    }

    private var fluidColors: Array<UIColor> {
        if palette.count >= 3 { return palette }
        if let average = average {
            return [
                average,
                average.hueShifted(by: 0.07),
                average.hueShifted(by: -0.08),
                average.darkened(by: 0.3),
            ]
        }
        return [
            UIColor(red: 0.62, green: 0.16, blue: 0.26, alpha: 1),
            UIColor(red: 0.34, green: 0.16, blue: 0.48, alpha: 1),
            UIColor(red: 0.68, green: 0.32, blue: 0.18, alpha: 1),
            UIColor(red: 0.18, green: 0.28, blue: 0.48, alpha: 1),
        ]
    }

    /// One soft blob: a multi-stop radial gradient (Gaussian-style falloff,
    /// not a hard circle) drifting between two points forever.
    private func blob(
        _ color: UIColor,
        diameter: CGFloat,
        from start: CGPoint,
        to end: CGPoint,
        duration: Double,
        delay: Double
    ) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [
                        Color(uiColor: color).opacity(0.85),
                        Color(uiColor: color).opacity(0.45),
                        Color(uiColor: color).opacity(0.12),
                        Color(uiColor: color).opacity(0),
                    ],
                    center: .center,
                    startRadius: 0,
                    endRadius: diameter / 2
                )
            )
            .frame(width: diameter, height: diameter)
            .position(x: drift ? end.x : start.x, y: drift ? end.y : start.y)
            .animation(
                .easeInOut(duration: duration).repeatForever(autoreverses: true).delay(delay),
                value: drift
            )
    }

    // MARK: - Tonal color

    private var tonalLayer: some View {
        ZStack {
            Color(uiColor: tint.darkened(by: amoled ? 0.88 : 0.58))
                .ignoresSafeArea()
            GeometryReader { geo in
                // Soft glow from the artwork color, positioned relative to
                // the screen so it lands the same on a 4-inch SE.
                Circle()
                    .fill(Color(uiColor: tint).opacity(0.3))
                    .frame(width: geo.size.width * 1.15, height: geo.size.width * 1.15)
                    .blur(radius: 80)
                    .position(x: geo.size.width / 2, y: geo.size.height * 0.18)
            }
            .ignoresSafeArea()
        }
    }
}
