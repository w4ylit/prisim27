import SwiftUI
import Perception

/// Library: albums and artists as shelves of square cards (BitChord's Library), with Show all
/// opening the full grid or list, then the songs with the real format readout on every row.
struct LibraryScreen: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var network: NetworkStatus
    @EnvironmentObject private var library: LocalLibrary
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    /// Show all on the Albums and Artists shelves: the full grid or list instead of five cards.
    @State private var showAllAlbums = false
    @State private var showAllArtists = false
    @AppStorage("prism.library.albumSort.v1") private var albumSortRaw = LibraryAlbumSort.name.rawValue
    @AppStorage("prism.library.albumColumns.v1") private var albumColumns = 2
    @State private var showImporter = false
    @State private var importNote: String?
    @EnvironmentObject private var session: YouTubeSession
    @EnvironmentObject private var downloads: DownloadStore

    var body: some View {
        WithPerceptionTracking {
            NavigationView {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .center) {
                            Text("Library")
                                .font(Theme.display(30))
                                .foregroundColor(Theme.textPrimary)
                            Spacer()
                            Text(importNote ?? Fmt.count(library.tracks.count, "song"))
                                .font(Theme.micro(10))
                                .letterSpacing(0.8)
                                .foregroundColor(importNote == nil ? Theme.textTertiary : Theme.accent)
                                .lineLimit(1)
                            Button(action: { showImporter = true }) {
                                Image(systemName: "plus")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(Theme.background)
                                    .frame(width: 30, height: 30)
                                    .background(Theme.accent)
                                    .clipShape(Circle())
                            }
                            .buttonStyle(PressShrinkStyle())
                            .accessibilityLabel("Add music files")
                            SettingsGear(size: 30)
                        }
                        .padding(.top, 4)

                        if session.isSignedIn || YouTubeAuth.isSignedIn {
                            NavigationLink(destination: AccountScreen()) {
                                HStack(spacing: 10) {
                                    Image(systemName: "person.crop.circle")
                                        .font(.system(size: 15))
                                        .foregroundColor(Theme.accent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("From YouTube Music")
                                            .font(Theme.body(13))
                                            .foregroundColor(Theme.textPrimary)
                                        Text("Liked songs, albums, playlists")
                                            .font(Theme.micro(9))
                                            .foregroundColor(Theme.textTertiary)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(Theme.textTertiary)
                                }
                                .padding(12)
                                .panel(radius: Theme.corner)
                            }
                            .buttonStyle(.plain)
                        }

                        libraryBlocks

                        if !downloads.tracks.isEmpty {
                            NavigationLink(destination: DownloadsScreen()) {
                                HStack(spacing: 10) {
                                    Image(systemName: "arrow.down.circle")
                                        .font(.system(size: 15))
                                        .foregroundColor(Theme.accent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Offline")
                                            .font(Theme.body(13))
                                            .foregroundColor(Theme.textPrimary)
                                        Text("\(Fmt.count(downloads.tracks.count, "song")) · \(Fmt.bytes(downloads.tracks.reduce(Int64(0)) { $0 + $1.sizeBytes }))")
                                            .font(Theme.micro(9))
                                            .foregroundColor(Theme.textTertiary)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(Theme.textTertiary)
                                }
                                .padding(12)
                                .panel(radius: Theme.corner)
                            }
                            .buttonStyle(.plain)
                        }

                        albumsShelf
                        artistsShelf
                        songsShelf
                    }
                    .padding(.horizontal, Theme.gutter)
                    .background(StickyScrollTracker(space: "library"))
                }
                .bottomContentInset()
                .background(PendingPageLink(tab: .library))
                .background(Theme.background.ignoresSafeArea())
                .prismStickyTabHeader(title: ShellTab.library.title, space: "library")
                .navigationBarHidden(true)
                .keepsSwipeBack()
            }
            .navigationViewStyle(.stack)
            .sheet(isPresented: $showImporter) {
                FileImporter { urls in
                    showImporter = false
                    guard !urls.isEmpty else { return }
                    let added = library.importFiles(urls)
                    importNote = added == 1 ? "Added 1 file" : "Added \(added) files"
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { importNote = nil }
                }
            }
    
        }
    }

    /// What used to sit on Home. Offline this is the front page, so the numbers
    /// and the two big actions live here; the scanning state and the empty note
    /// show in both states, because they are status rather than chrome.
    @ViewBuilder
    private var libraryBlocks: some View {
        if library.isScanning {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.7)
                Text("Scanning…")
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textSecondary)
            }
        }

        // The two big actions live here in both states: this screen is the library
        // whether or not there is a network, and hiding them made them look missing.
        HStack(spacing: 10) {
            PillButton(title: "Play All", systemImage: "play.fill", prominent: true) {
                player.playAll(library.tracks)
            }
            PillButton(title: "Shuffle All", systemImage: "shuffle") {
                player.playAll(library.tracks, shuffled: true)
            }
        }
        .disabled(library.tracks.isEmpty)
        .opacity(library.tracks.isEmpty ? 0.45 : 1)

        HStack(alignment: .top, spacing: 10) {
            StatCard(title: "All time") {
                VStack(alignment: .leading, spacing: 6) {
                    Text(Fmt.listening(app.listeningSeconds))
                        .font(Theme.display(22))
                        .foregroundColor(Theme.textPrimary)
                    HStack(spacing: 2) {
                        ForEach(0..<12, id: \.self) { index in
                            RoundedRectangle(cornerRadius: 1)
                                .fill(segmentOn(index) ? Theme.textTertiary : Theme.panelLift)
                                .frame(height: 4)
                        }
                    }
                }
            }
            StatCard(title: "Library") {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Fmt.count(library.tracks.count, "song"))
                        .font(Theme.title(14))
                        .foregroundColor(Theme.textPrimary)
                    Text(Fmt.count(app.playCount, "play"))
                        .font(Theme.title(14))
                        .foregroundColor(Theme.textPrimary)
                    Text("\(Fmt.percent(library.hiResShare)) hi-res")
                        .font(Theme.title(14))
                        .foregroundColor(Theme.accent)
                }
            }
        }
    }

    /// Crest's segmented level bar, as listening share of a 10-hour reference.
    private func segmentOn(_ index: Int) -> Bool {
        let fraction = min(1, app.listeningSeconds / (10 * 3600))
        return Double(index) / 12.0 < fraction
    }

    /// The Albums and Artists shelves: a title, then a row of at most five cards. Show all opens the
    /// full grid (albums, with the sort and column controls) or the full list (artists).
    private var albumsShelf: some View {
        let albums = sortedAlbums
        return VStack(alignment: .leading, spacing: 0) {
            if !albums.isEmpty {
                shelfTitle("Albums", showAll: albums.count > Self.shelfCap, expanded: $showAllAlbums)
                if showAllAlbums {
                    albumControls
                        .padding(.bottom, 6)
                    albumGrid
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(Array(albums.prefix(Self.shelfCap))) { album in
                                NavigationLink(destination: AlbumDetailScreen(group: album)) {
                                    GroupCard(group: album)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private var artistsShelf: some View {
        let artists = library.artists
        return VStack(alignment: .leading, spacing: 0) {
            if !artists.isEmpty {
                shelfTitle("Artists", showAll: artists.count > Self.shelfCap, expanded: $showAllArtists)
                if showAllArtists {
                    artistList
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(Array(artists.prefix(Self.shelfCap))) { artist in
                                NavigationLink(destination: AlbumDetailScreen(group: artist)) {
                                    VStack(spacing: 8) {
                                        ArtworkView(image: artist.artwork, size: 88, radius: 44)
                                        Text(artist.title)
                                            .font(Theme.body(12))
                                            .foregroundColor(Theme.textPrimary)
                                            .lineLimit(1)
                                    }
                                    .frame(width: 88)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    /// Five cards to a shelf before Show all.
    private static let shelfCap = 5

    /// A shelf's title with Show all / Show less, when there is more than the shelf holds.
    private func shelfTitle(_ title: String, showAll: Bool, expanded: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 8) {
            ShelfTitle(text: title)
            if showAll {
                Button {
                    expanded.wrappedValue.toggle()
                } label: {
                    Text(expanded.wrappedValue ? "Show less" : "Show all")
                        .font(Theme.detail(13))
                        .foregroundColor(Theme.accent)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var songsShelf: some View {
        VStack(alignment: .leading, spacing: 0) {
            ShelfTitle(text: "Songs")
            songList
        }
    }

    @ViewBuilder
    private var songList: some View {
        if library.tracks.isEmpty {
            VStack(spacing: 14) {
                EmptyNote(
                    icon: "music.note.list",
                    title: "Nothing here yet",
                    message: "Add audio files, or drop them into the app's folder in the Files app — either way they appear here with their real codec and bitrate."
                )
                Button(action: { showImporter = true }) {
                    Label("Add Files", systemImage: "plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Theme.background)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Theme.accent)
                        .clipShape(Capsule())
                }
                .buttonStyle(PressShrinkStyle())
            }
        } else {
            LazyVStack(spacing: 0) {
                ForEach(library.tracks) { track in
                    Button(action: {
                        player.play(track, in: library.tracks)
                    }) {
                        TrackRow(track: track, isCurrent: player.current?.id == track.id)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        TrackMenuItems(track: track)
                        Divider()
                        if downloads.isDownloaded(track) {
                            Button {
                                downloads.remove(track)
                            } label: {
                                Label("Remove download", systemImage: "trash")
                            }
                        } else {
                            Button {
                                downloads.download([track])
                            } label: {
                                Label("Keep offline", systemImage: "arrow.down.circle")
                            }
                        }
                    }
                    Divider().background(Theme.edge).padding(.leading, 58)
                }
            }
        }
    }

    private var sortedAlbums: [TrackGroup] {
        let albums = library.albums
        switch LibraryAlbumSort(rawValue: albumSortRaw) ?? .name {
        case .name:
            return albums.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .nameDescending:
            return albums.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedDescending }
        case .artist:
            return albums.sorted { $0.subtitle.localizedCaseInsensitiveCompare($1.subtitle) == .orderedAscending }
        }
    }

    /// Sort and column count for the albums grid. Both are remembered.
    private var albumControls: some View {
        let sort = LibraryAlbumSort(rawValue: albumSortRaw) ?? .name
        return HStack(spacing: 10) {
            Menu {
                ForEach(LibraryAlbumSort.allCases) { choice in
                    Button(choice.title) { albumSortRaw = choice.rawValue }
                }
            } label: {
                Label("Sort: \(sort.title)", systemImage: "arrow.up.arrow.down")
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textSecondary)
            }
            Spacer(minLength: 0)
            Menu {
                Button("2 columns") { albumColumns = 2 }
                Button("3 columns") { albumColumns = 3 }
            } label: {
                Label(albumColumns == 3 ? "3 columns" : "2 columns",
                      systemImage: albumColumns == 3 ? "square.grid.3x3" : "square.grid.2x2")
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textSecondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .panel(radius: Theme.corner)
    }

    private var albumGrid: some View {
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(), spacing: albumColumns >= 3 ? 10 : 12),
                count: albumColumns >= 3 ? 3 : 2
            ),
            spacing: 16
        ) {
            ForEach(sortedAlbums) { album in
                NavigationLink(destination: AlbumDetailScreen(group: album)) {
                    GroupCard(group: album)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var artistList: some View {
        LazyVStack(spacing: 0) {
            ForEach(library.artists) { artist in
                NavigationLink(destination: AlbumDetailScreen(group: artist)) {
                    HStack(spacing: 12) {
                        ArtworkView(image: artist.artwork, size: 46, radius: 23)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(artist.title)
                                .font(Theme.title(15))
                                .foregroundColor(Theme.textPrimary)
                                .lineLimit(1)
                            Text("\(artist.subtitle) · \(Fmt.count(artist.tracks.count, "song"))")
                                .font(Theme.body(13))
                                .foregroundColor(Theme.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Theme.textTertiary)
                    }
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider().background(Theme.edge).padding(.leading, 58)
            }
        }
    }
}

/// How the albums grid is ordered. Remembered in Library's controls.
enum LibraryAlbumSort: String, CaseIterable, Identifiable {
    case name, nameDescending, artist

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: return "Name"
        case .nameDescending: return "Name, Z to A"
        case .artist: return "Artist"
        }
    }
}
