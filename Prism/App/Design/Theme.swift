import SwiftUI

/// The app's design tokens. Dark-first like the reference apps (Crest, BitChord,
/// Trop): a near-black canvas, panels with a hairline edge, one accent, and a
/// type ramp built for 320×568 first.
enum Theme {
    // MARK: Colours

    static let accent = Color(red: 0.98, green: 0.22, blue: 0.29)
    static let background = Color(red: 0.035, green: 0.035, blue: 0.043)
    static let backgroundLift = Color(red: 0.06, green: 0.06, blue: 0.07)
    static let panel = Color(white: 0.10)
    static let panelLift = Color(white: 0.14)
    static let edge = Color.white.opacity(0.08)
    static let edgeStrong = Color.white.opacity(0.16)
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.62)
    static let textTertiary = Color.white.opacity(0.40)
    static let hairline = Color.white.opacity(0.14)

    // MARK: Metrics

    static let gutter: CGFloat = 16
    static let corner: CGFloat = 14
    static let cornerSmall: CGFloat = 10
    static let artCorner: CGFloat = 10
    // Measured from the live views, not estimated: the tab bar is 53pt and the mini
    // player 64pt as drawn. The old 58/62 were declarations that had quietly drifted
    // from the layout, which is how reserved space ends up wrong in one place and
    // right in another.
    static let tabBarHeight: CGFloat = 53
    static let dockHeight: CGFloat = 64

    // MARK: Type

    /// Screen title — big and tight, the Crest/BitChord look.
    static func display(_ size: CGFloat = 30) -> Font {
        .system(size: size, weight: .bold)
    }

    static func title(_ size: CGFloat = 17) -> Font {
        .system(size: size, weight: .semibold)
    }

    static func body(_ size: CGFloat = 15) -> Font {
        .system(size: size, weight: .regular)
    }

    static func detail(_ size: CGFloat = 12) -> Font {
        .system(size: size, weight: .medium)
    }

    /// The technical readout (codec · resolution · bitrate) — monospaced so
    /// numbers do not jitter between tracks.
    static func mono(_ size: CGFloat = 11) -> Font {
        .system(size: size, weight: .medium, design: .monospaced)
    }

    /// Uppercase micro label, letter-spaced.
    static func micro(_ size: CGFloat = 11) -> Font {
        .system(size: size, weight: .semibold)
    }
}

/// One panel background: dark fill, hairline border, continuous corners.
struct PanelBackground: ViewModifier {
    var radius: CGFloat = Theme.corner
    var fill: Color = Theme.panel

    func body(content: Content) -> some View {
        content
            .background {
                if Glass.enabled {
                    GlassSurface(radius: radius, tint: fill, strength: 0.34)
                } else {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(fill)
                        .overlay(
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .strokeBorder(Theme.edge, lineWidth: 1)
                        )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

extension View {
    func panel(radius: CGFloat = Theme.corner, fill: Color = Theme.panel) -> some View {
        modifier(PanelBackground(radius: radius, fill: fill))
    }
}
