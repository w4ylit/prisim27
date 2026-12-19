import Foundation

/// The four roots of the shell.
enum ShellTab: String, CaseIterable, Identifiable {
    case home, library, search, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .library: return "Library"
        case .search: return "Search"
        case .settings: return "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .library: return "square.stack.fill"
        case .search: return "magnifyingglass"
        case .settings: return "slider.horizontal.3"
        }
    }

    var inactiveSymbol: String {
        switch self {
        case .home: return "house"
        case .library: return "square.stack"
        case .search: return "magnifyingglass"
        case .settings: return "slider.horizontal.3"
        }
    }
}
