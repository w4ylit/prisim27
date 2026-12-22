import SwiftUI

/// Library: songs, albums and artists over the same filtered list, with the
/// real format readout on every row.
struct LibraryScreen: View {
    enum Mode: String, CaseIterable, Identifiable {
        case songs, albums, artists

        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var network: NetworkStatus
    @EnvironmentObject private var library: LocalLibrary
    @EnvironmentObject private var player: LocalPlayer
    @State private var mode: Mode = .songs
    @State private var showImporter = false
    @State private var importNote: String?
    @EnvironmentObject private var session: YouTubeSession
    @EnvironmentObject private var downloads: DownloadStore

    var body: some View {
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
                            .tracking(0.8)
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

                    segmented

                    switch mode {
                    case .songs:
                        songList
                    case .albums:
                        albumGrid
                    case .artists:
                        artistList
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .background(StickyScrollTracker(space: "library"))
            }
            .bottomContentInset()
            .background(Theme.background.ignoresSafeArea())
            .prismStickyTabHeader(title: ShellTab.library.title, space: "library")
            .navigationBarHidden(true)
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

    private var segmented: some View {
        HStack(spacing: 6) {
            ForEach(Mode.allCases) { entry in
                let selected = entry == mode
                Button(action: { mode = entry }) {
                    Text(entry.title.uppercased())
                        .font(Theme.micro(10))
                        .tracking(1.1)
                        .foregroundColor(selected ? Theme.background : Theme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(selected ? Theme.textPrimary : Theme.panel)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
            }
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
                        Button {
                            player.playNextOrStart(track)
                        } label: {
                            Label("Play next", systemImage: "arrow.turn.down.right")
                        }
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

    private var albumGrid: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
            spacing: 16
        ) {
            ForEach(library.albums) { album in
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
