import SwiftUI

/// Design tokens lifted from the BitChord donor (Theme.swift /
/// BrowseMetrics) — the new app wears the donor's language from day one.
/// Dark-only for now; the light variant arrives with the theme system.
enum Theme {
    /// Donor `AppTheme.accentRed`, kept as a string for assertions.
    static let accentHex = "FA2D48"
    static let accent = Color(red: 250.0 / 255.0, green: 45.0 / 255.0, blue: 72.0 / 255.0)

    /// Donor `AppTheme.gutter`.
    static let gutter: CGFloat = 16
    /// Donor `AppTheme.artCorner`.
    static let artCorner: CGFloat = 8

    static let background = Color.black
    static let primary = Color.white
    static let secondary = Color.white.opacity(0.6)
    static let tertiary = Color.white.opacity(0.35)
    static let fieldFill = Color.white.opacity(0.1)
    static let controlFill = Color.white.opacity(0.12)
    static let divider = Color.white.opacity(0.15)
}
