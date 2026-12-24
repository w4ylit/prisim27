import SwiftUI

/// The app's design tokens. Dark-first like the reference apps (Crest, BitChord,
/// Trop): a near-black canvas, panels with a hairline edge, one accent, and a
/// type ramp built for 320×568 first.
enum Theme {
    // MARK: Colours

    // MARK: - The accent

    /// The accent, as a **value** rather than a constant.
    ///
    /// The owner pointed at Lily's "make it yours": a handful of colours, chosen once, and the
    /// whole app follows. That needs the accent to be readable at body-evaluation time and
    /// changeable without a rebuild, so it is a computed property over a stored choice —
    /// source-compatible with every `Theme.accent` already in the app, and no call site had to
    /// learn anything. What makes the change visible is that `AppState` publishes the choice,
    /// and almost every screen observes it.
    static var accent: Color {
        accentColor(for: accentChoice)
    }

    /// The nine on offer, plus the app's own. Names are the API: the choice is stored by name
    /// so a palette can be added or reordered without invalidating what somebody picked.
    static let accentChoices: [(name: String, hex: String)] = [
        ("Prism", "#fa3849"),
        ("Coral", "#ff6a3d"),
        ("Periwinkle", "#7c8cff"),
        ("Mint", "#2dd4a7"),
        ("Amber", "#f5c542"),
        ("Rose", "#ff5c8a"),
        ("Sky", "#4cc3ff"),
        ("Violet", "#a78bfa"),
        ("Lime", "#a3e635"),
    ]

    private static let accentKey = "prism.accentChoice"

    private(set) static var accentChoice: String =
        UserDefaults.standard.string(forKey: accentKey) ?? "Prism"

    static func setAccent(_ name: String) {
        guard accentChoices.contains(where: { $0.name == name }) else { return }
        accentChoice = name
        UserDefaults.standard.set(name, forKey: accentKey)
    }

    static func accentColor(for name: String) -> Color {
        let hex = accentChoices.first { $0.name == name }?.hex ?? "#fa3849"
        return Color(themeHex: hex)
    }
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
    /// Padding inside a card. Every card uses this, so they line up.
    static let cardPadding: CGFloat = 14
    /// Space between one section and the next, and between items inside a section.
    static let sectionGap: CGFloat = 18
    static let itemGap: CGFloat = 12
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
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if Glass.enabled {
            content
                .background { GlassSurface(radius: radius, tint: fill, strength: 0.34) }
                .clipShape(shape)
        } else {
            // The content is clipped to the shape, but the shadow sits on the background shape
            // beneath it, so the shadow is not clipped away. A faint lighter top edge gives the
            // panel a lit surface without a heavier border.
            content
                .clipShape(shape)
                .background {
                    shape
                        .fill(fill)
                        .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
                }
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.10), Theme.edge],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                }
        }
    }
}

extension View {
    func panel(radius: CGFloat = Theme.corner, fill: Color = Theme.panel) -> some View {
        modifier(PanelBackground(radius: radius, fill: fill))
    }
}


extension Color {
    /// "#rrggbb" as a colour. Not a general-purpose parser: the only strings it sees are the
    /// palette's own, and a bad one falls back rather than trapping in a view body.
    init(themeHex hex: String) {
        var digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        if digits.count == 3 {
            digits = digits.map { "\($0)\($0)" }.joined()
        }
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else {
            self.init(red: 0.98, green: 0.22, blue: 0.29)
            return
        }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
