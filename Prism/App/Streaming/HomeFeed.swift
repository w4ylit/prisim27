import Foundation

/// The state behind the home page: chips, shelves, and the two ways it can go
/// wrong (no network, an answer we could not parse).
@MainActor
final class HomeFeed: ObservableObject {
    /// One feed for the app, not one per visit. Switching tabs used to build a
    /// new `HomeScreen`, and a fresh `HomeFeed` with it, so every return to Home
    /// asked YouTube Music again — which is both slow and rude to the service.
    static let shared = HomeFeed()

    /// Anything younger than this is served from memory. The home feed does not
    /// change by the minute, and the user can always pull the retry button.
    private let lifetime: TimeInterval = 600
    private var fetchedAt: Date?
    @Published private(set) var shelves: [HomeShelf] = []
    @Published private(set) var chips: [HomeItem] = []
    @Published private(set) var isLoading = false
    @Published private(set) var error: String?

    private init() {}

    /// Loads once, then not again until the copy goes stale.
    func loadIfNeeded() {
        guard !isLoading else { return }
        if let fetchedAt, Date().timeIntervalSince(fetchedAt) < lifetime, !shelves.isEmpty {
            return
        }
        reload()
    }

    /// Swaps the copy out for a fresh one, whether or not it is stale.
    func refresh() { reload() }

    // MARK: - Collections

    /// Album and playlist pages, kept per browse id for the session. Opening the
    /// same card twice must not re-fetch a page that has not changed.
    private var collections: [String: [InnerTubeCachedTrack]] = [:]

    struct InnerTubeCachedTrack {
        let tracks: [RemoteTrack]
        let at: Date
    }

    func cachedCollection(_ browseID: String) -> [RemoteTrack]? {
        guard let entry = collections[browseID],
              Date().timeIntervalSince(entry.at) < lifetime
        else { return nil }
        return entry.tracks
    }

    func remember(_ tracks: [RemoteTrack], for browseID: String) {
        collections[browseID] = InnerTubeCachedTrack(tracks: tracks, at: Date())
    }

    func reload() {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        Trace.mark("home.load")

        Task {
            do {
                async let feed = YTMusicHome.feed()
                async let moods = YTMusicHome.moods()
                let (shelves, moodsFound) = try await (feed, moods)
                self.shelves = shelves
                self.chips = Array(moodsFound.prefix(8))
                self.fetchedAt = Date()
                Trace.mark("home \(shelves.count) shelves, \(self.chips.count) chips")
            } catch {
                self.error = error.localizedDescription
                self.fetchedAt = nil
                Trace.mark("home failed: \(error.localizedDescription.prefix(40))")
            }
            self.isLoading = false
        }
    }
}
