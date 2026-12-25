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

/// One page, as asked for.
///
/// Either a group already in the library, a catalogue page behind a browse id, or a name
/// that has to become an id first — which is what the player has: a track's artist and album
/// are text, and a local file has no ids at all.
struct PageRequest: Identifiable, Hashable {
    enum Lookup: Hashable {
        case artist(String)
        case album(artist: String, album: String)
    }

    let title: String
    var group: TrackGroup?
    var browseID: String?
    var lookup: Lookup?
    /// The cover the player was showing when the album was opened from it. That is the record's
    /// own sleeve, so the page uses it before anything it finds for itself.
    var artworkData: Data?

    var id: String {
        if let browseID { return browseID }
        if let lookup {
            switch lookup {
            case .artist(let name): return "artist:" + name
            case .album(let artist, let album): return "album:" + artist + ":" + album
            }
        }
        if let group { return group.id }
        return title
    }
}

/// The page bar for a lookup that has not yet become a page: a back chevron and the title.
/// Once a page is found, its own bar takes over and the system bar is restored. The view
/// tree is the same either way, so the page underneath is not rebuilt when that happens.
private struct LookupBarIfNeeded: ViewModifier {
    let title: String
    let active: Bool

    @Environment(\.presentationMode) private var presentation

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if active {
                    HStack(spacing: 8) {
                        Button {
                            presentation.wrappedValue.dismiss()
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundColor(Theme.textPrimary)
                                .frame(width: 34, height: 34)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressShrinkStyle())
                        .accessibilityLabel("Back")

                        Text(title)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(Theme.textPrimary)
                            .lineLimit(1)

                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Theme.gutter)
                    .frame(height: 48)
                    .background(Theme.background)
                }
            }
            // Always hidden. The lookup draws its own bar while it looks, and every page it leads
            // to hides the system bar itself. Turning it back on here overrode those pages and put
            // a black bar with a blue back button over them.
            .navigationBarHidden(true)
            .keepsSwipeBack()
    }
}

/// A link to a catalogue page, picking the screen the id needs.
struct RemoteDestination: View {
    let title: String
    let browseID: String
    var artworkData: Data? = nil

    var body: some View {
        if RemoteLink.isArtist(browseID) {
            ArtistScreen(browseID: browseID, title: title)
        } else {
            CollectionScreen(title: title, browseID: browseID, artworkData: artworkData)
        }
    }
}

/// A page that has to be found before it can be shown.
///
/// The name is sent to YouTube Music the way a person would have typed it, and the answer is
/// remembered. When nothing comes back and the library knows the artist or the album anyway,
/// the library's own page is shown instead — a link that opens something is worth more than
/// a link that opens "not found".
struct LookupScreen: View {
    let request: PageRequest

    @State private var browseID: String?
    @State private var isLoading = true
    @State private var message: String?

    var body: some View {
        Group {
            if let browseID {
                RemoteDestination(title: request.title, browseID: browseID, artworkData: request.artworkData)
            } else if isLoading {
                // Loading comes before the group fallback: otherwise a page that owns the
                // album would show it for the half-second before the catalogue answers,
                // and then replace it with a different page.
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Finding this page…")
                        .font(Theme.body(12))
                        .foregroundColor(Theme.textTertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.background.ignoresSafeArea())
            } else if let group = request.group {
                AlbumDetailScreen(group: group)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundColor(Theme.textTertiary)
                    Text(message ?? "No page found for this.")
                        .font(Theme.body(12))
                        .foregroundColor(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 28)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.background.ignoresSafeArea())
            }
        }
        .modifier(LookupBarIfNeeded(
            title: request.title,
            active: browseID == nil && (isLoading || request.group == nil)
        ))
        .onAppear(perform: resolve)
    }

    private func resolve() {
        guard let lookup = request.lookup, browseID == nil else { return }
        isLoading = true
        message = nil
        Task {
            var found: String?
            switch lookup {
            case .artist(let name):
                found = await PageLookup.artistID(named: name)
            case .album(let artist, let album):
                found = await PageLookup.albumID(artist: artist, album: album)
            }
            if found == nil, request.group == nil {
                message = "YouTube Music had no page for this one."
            }
            browseID = found
            isLoading = false
        }
    }
}

/// The screen a page request opens. Search pushes it, so it has the navigation stack of the
/// tab it sits in and a back chevron, like any page tapped in Search.
struct PageDestination: View {
    let request: PageRequest

    var body: some View {
        // Every page a link opens gets the swipe back, whatever screen it is.
        Group {
        if let browseID = request.browseID {
            RemoteDestination(title: request.title, browseID: browseID, artworkData: request.artworkData)
        } else if request.lookup != nil {
            LookupScreen(request: request)
        } else if let group = request.group {
            AlbumDetailScreen(group: group)
        } else {
            Text("Nothing to show here.")
                .font(Theme.body(13))
                .foregroundColor(Theme.textTertiary)
        }
        }
        .keepsSwipeBack()
    }
}
