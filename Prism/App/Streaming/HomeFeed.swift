import Foundation

/// The state behind the home page: chips, shelves, and the two ways it can go
/// wrong (no network, an answer we could not parse).
@MainActor
final class HomeFeed: ObservableObject {
    @Published private(set) var shelves: [HomeShelf] = []
    @Published private(set) var chips: [HomeItem] = []
    @Published private(set) var isLoading = false
    @Published private(set) var error: String?

    private var loaded = false

    /// Loads once. Pull to refresh calls `reload`.
    func loadIfNeeded() {
        guard !loaded, !isLoading else { return }
        reload()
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
                self.loaded = !shelves.isEmpty
                Trace.mark("home \(shelves.count) shelves, \(self.chips.count) chips")
            } catch {
                self.error = error.localizedDescription
                Trace.mark("home failed: \(error.localizedDescription.prefix(40))")
            }
            self.isLoading = false
        }
    }
}
