import SwiftUI

/// Which page a browse id opens.
///
/// YouTube Music answers one endpoint for everything, so the id is the only thing that
/// says what a page is: a channel starts with `UC`, an album with `MPRE`, a playlist with
/// `VL`, a mood with `FEmusic`. Only the channel is treated differently, and only because
/// its answer is a different shape — an artist has a header and its top songs, not a list
/// of tracks.
enum RemoteLink {
    static func isArtist(_ browseID: String) -> Bool {
        browseID.hasPrefix("UC")
    }
}

/// One page, as asked for. Either a group already in the library — an artist or an album —
/// or a catalogue page behind a browse id.
struct PageRequest: Identifiable, Hashable {
    let title: String
    var group: TrackGroup?
    var browseID: String?

    var id: String { browseID ?? group?.id ?? title }
}

/// A link to a catalogue page, picking the screen the id needs.
struct RemoteDestination: View {
    let title: String
    let browseID: String

    var body: some View {
        if RemoteLink.isArtist(browseID) {
            ArtistScreen(browseID: browseID, title: title)
        } else {
            CollectionScreen(title: title, browseID: browseID)
        }
    }
}

/// A page opened from somewhere with no stack of its own: the player.
///
/// The player is not a screen — it is an overlay mounted outside every tab, so it has
/// nowhere to push. It asks the shell instead, and the shell presents this. The sheet keeps
/// a navigation stack of its own, so a page inside it can still open another page, which
/// is what makes the artist page's album tiles work when they arrive.
struct PageSheet: View {
    let request: PageRequest
    @EnvironmentObject private var app: AppState

    var body: some View {
        NavigationView {
            Group {
                if let browseID = request.browseID {
                    RemoteDestination(title: request.title, browseID: browseID)
                } else if let group = request.group {
                    AlbumDetailScreen(group: group)
                } else {
                    Text("Nothing to show here.")
                        .font(Theme.body(13))
                        .foregroundColor(Theme.textTertiary)
                }
            }
            // Leading, so it cannot be confused with the album page's own trailing Pin.
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { app.page = nil }
                        .font(Theme.detail(13))
                        .foregroundColor(Theme.accent)
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}
