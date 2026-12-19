import SwiftUI

/// Which chrome theme the library screens use (Settings → Theme).
enum AppThemeMode: String, CaseIterable {
    case dark
    case light
}

/// Color tokens for the app chrome (library, search, sheets, settings).
/// The player keeps its own artwork-driven backgrounds regardless of theme.
/// Tuned for the 4-inch iPhone SE first: high contrast in both modes.
struct AppTheme {
    let mode: AppThemeMode
    let amoled: Bool

    static func current(_ raw: String, amoled: Bool = false) -> AppTheme {
        AppTheme(mode: AppThemeMode(rawValue: raw) ?? .dark, amoled: amoled)
    }

    var background: Color {
        switch mode {
        case .dark: return amoled ? .black : Color(red: 0.05, green: 0.05, blue: 0.07)
        case .light: return .white
        }
    }

    /// Cards, chips, and other raised fills.
    var elevated: Color {
        mode == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.05)
    }

    /// Buttons/rows that need a subtle pressable fill.
    var controlFill: Color {
        mode == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.06)
    }

    /// Search field / input backgrounds.
    var fieldFill: Color {
        mode == .dark ? Color.white.opacity(0.1) : Color.black.opacity(0.05)
    }

    var primaryText: Color {
        mode == .dark ? .white : .black
    }

    var secondaryText: Color {
        mode == .dark ? Color.white.opacity(0.6) : Color.black.opacity(0.55)
    }

    var tertiaryText: Color {
        mode == .dark ? Color.white.opacity(0.45) : Color.black.opacity(0.4)
    }

    var divider: Color {
        mode == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.1)
    }

    var stroke: Color {
        mode == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.08)
    }

    /// Musyonchez-style red works on both backgrounds.
    var accent: Color { .appleMusicRed }

    var preferredColorScheme: ColorScheme {
        mode == .dark ? .dark : .light
    }
}
