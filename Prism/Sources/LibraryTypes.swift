import SwiftUI

/// Browse categories behind the Library rows (salvaged from the template).
enum LibraryCategory: String, Identifiable {
    case playlists = "Playlists"
    case albums = "Albums"
    case songs = "Songs"
    var id: String { rawValue }
}

/// Which library sheet the root presents (one at a time). Browse categories
/// and group detail share a single slot — competing sheet hosts in the same
/// hierarchy were causing an open/close loop on album sheets (template
/// rule, kept verbatim).
enum LibrarySheetItem: Identifiable {
    case category(LibraryCategory)
    case group(MediaGroup)

    var id: String {
        switch self {
        case .category(let page): return "category_\(page.rawValue)"
        case .group(let group): return "group_\(group.id)"
        }
    }
}

extension Color {
    /// The shared red — the donor's accentRed (FA2D48) to within a rounding
    /// step, so template rows and donor screens light the same.
    static let appleMusicRed = Color(red: 0.98, green: 0.18, blue: 0.28)
}

/// Shared shell state: the single sheet host, the player presentation and
/// the error alert all hang off the root.
final class ShellState: ObservableObject {
    @Published var showPlayer = false
    @Published var librarySheet: LibrarySheetItem?
}
