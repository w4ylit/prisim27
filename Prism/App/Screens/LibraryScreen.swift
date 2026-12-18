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
    @EnvironmentObject private var library: LocalLibrary
    @EnvironmentObject private var player: LocalPlayer
    @State private var mode: Mode = .songs
    @State private var showImporter = false
    @State private var importNote: String?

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
                    }
                    .padding(.top, 4)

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
                .padding(.bottom, 12)
            }
            .background(Theme.background.ignoresSafeArea())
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
