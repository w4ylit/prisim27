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
    /// companion colors for the fluid background from one artwork color).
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

/// Full-screen background for the Now Playing screen. All three styles read
/// the current artwork (and its extracted average color) so the screen
/// re-tints smoothly as tracks change.
struct PlayerBackground: View {
    let style: PlayerBackgroundStyle
    let amoled: Bool
    let artwork: UIImage?
    let average: UIColor?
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

    // MARK: - Styles

    private var blurredLayer: some View {
        Group {
            if let img = artwork {
                GeometryReader { geo in
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .blur(radius: 70)
                        .opacity(0.62)
                }
                .ignoresSafeArea()
            }
        }
    }

    private var fluidLayer: some View {
        ZStack {
            blob(tint, size: 420, from: (-70, -180), to: (50, -90), duration: 7.0, delay: 0)
            blob(tint.hueShifted(by: 0.07), size: 360, from: (90, 40), to: (-40, 130), duration: 8.5, delay: 0.8)
            blob(tint.hueShifted(by: -0.08), size: 320, from: (-110, 220), to: (30, 150), duration: 6.5, delay: 1.6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { drift = true }
    }

    private func blob(
        _ color: UIColor,
        size: CGFloat,
        from start: (CGFloat, CGFloat),
        to end: (CGFloat, CGFloat),
        duration: Double,
        delay: Double
    ) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [Color(uiColor: color).opacity(0.8), Color(uiColor: color).opacity(0)],
                    center: .center,
                    startRadius: 0,
                    endRadius: size / 2
                )
            )
            .frame(width: size, height: size)
            .blur(radius: 45)
            .offset(x: drift ? end.0 : start.0, y: drift ? end.1 : start.1)
            .animation(
                .easeInOut(duration: duration).repeatForever(autoreverses: true).delay(delay),
                value: drift
            )
    }

    private var tonalLayer: some View {
        ZStack {
            Color(uiColor: tint.darkened(by: amoled ? 0.88 : 0.58))
                .ignoresSafeArea()
            // Soft glow from the artwork color, kept subtle so text stays crisp.
            Circle()
                .fill(Color(uiColor: tint).opacity(0.3))
                .frame(width: 420, height: 420)
                .blur(radius: 90)
                .offset(y: -240)
        }
    }
}
