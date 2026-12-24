import Combine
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
    /// Speed Dial: the recommendations drawn from the shelves, as Metrolist builds them.
    @Published private(set) var speedDial: [HomeItem] = []
    /// Moods & genres, the chips YouTube Music puts under its feed.
    @Published private(set) var moods: [HomeItem] = []
    /// The chips above the feed, and the one chosen (nil for "All").
    @Published private(set) var chips: [HomeChip] = []
    @Published private(set) var activeChip: HomeChip?
    @Published private(set) var isLoading = false
    @Published private(set) var error: String?

    /// Reloads the feed when the signed-in account changes, so the home page is the account's own.
    private var accountChanges: AnyCancellable?

    private init() {
        accountChanges = YouTubeSession.shared.$generation
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor in
                    AccountScope.forget()
                    self?.reload()
                }
            }
    }

    /// Loads once, then not again until the copy goes stale.
    func loadIfNeeded() {
        guard !isLoading else { return }
        if let fetchedAt, Date().timeIntervalSince(fetchedAt) < lifetime, !shelves.isEmpty {
            return
        }
        reload()
    }

    /// Shows the feed for one chip, or the whole feed for nil. The shelves are asked for again.
    func select(_ chip: HomeChip?) {
        guard chip != activeChip else { return }
        activeChip = chip
        reload()
    }

    /// Swaps the copy out for a fresh one, whether or not it is stale.
    func refresh() { reload() }

    /// The manual refresh: forgets the account scope too, so a sign-in change is picked up, then
    /// waits for the load to finish.
    func refreshNow() async {
        AccountScope.forget()
        reload()
        while isLoading {
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    // MARK: - Collections

    /// Album, playlist and artist pages, kept per browse id for the session. Opening the
    /// same card twice must not re-fetch a page that has not changed — and now that a page
    /// carries a header as well as tracks, the header has to be kept with it, or the cover
    /// and the metadata would flash into place on every visit.
    private var collections: [String: CachedCollection] = [:]
    private var artists: [String: CachedArtist] = [:]

    struct CachedCollection {
        let page: RemoteCollection
        let at: Date
    }

    struct CachedArtist {
        let page: RemoteArtist
        let at: Date
    }

    func cachedCollection(_ browseID: String) -> RemoteCollection? {
        guard let entry = collections[browseID],
              Date().timeIntervalSince(entry.at) < lifetime
        else { return nil }
        return entry.page
    }

    func remember(_ page: RemoteCollection, for browseID: String) {
        collections[browseID] = CachedCollection(page: page, at: Date())
    }

    func cachedArtist(_ browseID: String) -> RemoteArtist? {
        guard let entry = artists[browseID],
              Date().timeIntervalSince(entry.at) < lifetime
        else { return nil }
        return entry.page
    }

    func remember(_ artist: RemoteArtist, for browseID: String) {
        artists[browseID] = CachedArtist(page: artist, at: Date())
    }

    func reload() {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        Trace.mark("home.load")

        Task {
            do {
                let page = try await YTMusicHome.feedPage(params: self.activeChip?.params)
                let shelves = page.shelves
                if !page.chips.isEmpty { self.chips = page.chips }
                let ordered = HomeShelfOrder.sorted(shelves)
                self.shelves = ordered
                self.speedDial = HomeShelfOrder.speedDial(from: ordered)
                self.fetchedAt = Date()
                // The moods are a second, smaller request. If it fails the chips from the last
                // answer stay, and the feed is not held back for them.
                if let moods = try? await YTMusicHome.moods(), !moods.isEmpty {
                    self.moods = moods
                }
                Trace.mark("home \(shelves.count) shelves")
                // What the account changes is visible here: the sign-in mode the request carried,
                // and the first shelf titles it returned.
                let mode = YouTubeAuth.isSignedIn ? "device" : (YouTubeSession.shared.isSignedIn ? "web" : "anonymous")
                let titles = shelves.prefix(4).map { $0.title }.joined(separator: " | ")
                Trace.mark("home auth \(mode): \(titles.prefix(160))")
            } catch {
                self.error = error.localizedDescription
                self.fetchedAt = nil
                Trace.mark("home failed: \(error.localizedDescription.prefix(40))")
            }
            self.isLoading = false
        }
    }
}
