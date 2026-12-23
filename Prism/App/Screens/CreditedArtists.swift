import SwiftUI

/// An artist's photo in a circle. The photo is the artist page's own picture, looked up by name
/// once and kept for the session; until it arrives, the placeholder shows.
struct CreditedArtistAvatar: View {
    let name: String
    var size: CGFloat = 56

    @State private var url: URL?

    var body: some View {
        RemoteArtwork(url: url, size: size, radius: size / 2)
            .task(id: name) {
                guard let id = await PageLookup.artistID(named: name),
                      let page = try? await YTArtist.page(browseID: id),
                      let picture = page.artworkURL
                else { return }
                url = picture
            }
    }
}
