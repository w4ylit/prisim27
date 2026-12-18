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

    var body: some View {
        NavigationView {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Library")
                            .font(Theme.display(30))
                            .foregroundColor(Theme.textPrimary)
                        Spacer()
                        Text(Fmt.count(library.tracks.count, "song"))
                            .font(Theme.micro(10))
                            .tracking(0.8)
                            .foregroundColor(Theme.textTertiary)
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
            EmptyNote(
                icon: "music.note.list",
                title: "Nothing here yet",
                message: "Files you add to the app's folder show up here with their codec and bitrate."
            )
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
