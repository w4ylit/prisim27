import SwiftUI

/// The four-tab shell: BitChord's structure (Home / Search / Library /
/// Downloads), named and icon'd for this app.
enum ShellTab: String, CaseIterable, Identifiable {
    case home
    case search
    case library
    case downloads

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .search: return "Search"
        case .library: return "Library"
        case .downloads: return "Downloads"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .search: return "magnifyingglass"
        case .library: return "square.stack.fill"
        case .downloads: return "arrow.down.circle.fill"
        }
    }
}
