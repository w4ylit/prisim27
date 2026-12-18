import SwiftUI

/// Browse categories behind the Library rows (salvaged from the template).
enum LibraryCategory: String, Identifiable {
    case playlists = "Playlists"
    case albums = "Albums"
    case songs = "Songs"
    var id: String { rawValue }
}

extension Color {
    /// The shared red — the donor's accentRed (FA2D48) to within a rounding
    /// step, so template rows and donor screens light the same.
    static let appleMusicRed = Color(red: 0.98, green: 0.18, blue: 0.28)
}

/// Shared shell state: the player presentation hangs off the root so the mini
/// bar, the player card and every screen agree on it.
final class ShellState: ObservableObject {
    @Published var showPlayer = false
}
