import SwiftUI

/// The photos of the artists on a multi-artist album, looked up by name once and kept for the
/// session. The album asks for them as soon as it opens, so the pill has them ready when tapped.
@MainActor
final class CreditedArtistPhotos: ObservableObject {
    static let shared = CreditedArtistPhotos()

    @Published private(set) var photos: [String: URL] = [:]
    private var inFlight: Set<String> = []

    /// Starts the lookup for each name that has no photo yet and is not already being looked up.
    func prefetch(_ names: [String]) {
        for name in names where photos[name] == nil && !inFlight.contains(name) {
            inFlight.insert(name)
            Task {
                let url = await Self.photo(for: name)
                inFlight.remove(name)
                if let url { photos[name] = url }
            }
        }
    }

    /// The artist page's own picture. Nil when the lookup fails, so a later open tries again.
    private static func photo(for name: String) async -> URL? {
        guard let id = await PageLookup.artistID(named: name),
              let page = try? await YTArtist.page(browseID: id)
        else { return nil }
        return page.artworkURL
    }
}

/// An artist's photo in a circle. Until it arrives, the placeholder shows.
struct CreditedArtistAvatar: View {
    let name: String
    var size: CGFloat = 56

    @ObservedObject private var photos = CreditedArtistPhotos.shared

    var body: some View {
        RemoteArtwork(url: photos.photos[name], size: size, radius: size / 2)
            .task(id: name) { CreditedArtistPhotos.shared.prefetch([name]) }
    }
}
