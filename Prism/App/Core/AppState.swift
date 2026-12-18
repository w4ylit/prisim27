import SwiftUI

/// App-wide UI state and the numbers Home shows. Playback and the library are
/// separate objects so a change in one never re-renders the other.
final class AppState: ObservableObject {
    @Published var selectedTab: ShellTab = .home
    @Published var showPlayer = false

    @Published private(set) var listeningSeconds: Double
    @Published private(set) var playCount: Int
    @Published private(set) var recentTrackIDs: [String]
    @Published var pinnedAlbumKey: String? {
        didSet { defaults.set(pinnedAlbumKey, forKey: Keys.pinned) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let listening = "prism.listeningSeconds"
        static let plays = "prism.playCount"
        static let recent = "prism.recentTrackIDs"
        static let pinned = "prism.pinnedAlbumKey"
    }

    init() {
        listeningSeconds = defaults.double(forKey: Keys.listening)
        playCount = defaults.integer(forKey: Keys.plays)
        recentTrackIDs = defaults.stringArray(forKey: Keys.recent) ?? []
        pinnedAlbumKey = defaults.string(forKey: Keys.pinned)
    }

    /// Called when the player starts a track: counts a play and pushes it onto
    /// the recently-played strip.
    func recordPlay(_ track: Track) {
        playCount += 1
        defaults.set(playCount, forKey: Keys.plays)

        recentTrackIDs.removeAll { $0 == track.id }
        recentTrackIDs.insert(track.id, at: 0)
        if recentTrackIDs.count > 20 { recentTrackIDs = Array(recentTrackIDs.prefix(20)) }
        defaults.set(recentTrackIDs, forKey: Keys.recent)
    }

    /// Called on pause/close with the elapsed time actually listened to.
    func recordListening(_ seconds: Double) {
        guard seconds > 1 else { return }
        listeningSeconds += seconds
        defaults.set(listeningSeconds, forKey: Keys.listening)
    }

    func recentlyPlayed(in library: [Track]) -> [Track] {
        let byID = Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
        return recentTrackIDs.compactMap { byID[$0] }
    }
}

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
