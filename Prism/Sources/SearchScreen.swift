import SwiftUI

// The donor search screen, fitted to ogSE: field, filter pills, browse
// grid when idle, Top Result + sectioned results when typing (ported
// from the template's stage-3 chrome, reworked onto the shell's
// environment).

/// Donor SearchFilter: the squarish pill row under the field.
private enum SearchFilter: String, CaseIterable, Identifiable {
    case all, songs, albums, playlists

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "All"
        case .songs: return "Songs"
        case .albums: return "Albums"
        case .playlists: return "Playlists"
        }
    }
}

struct SearchScreen: View {
    @EnvironmentObject private var engine: MusicEngine
    @EnvironmentObject private var shell: ShellState
    @State private var query = ""
    @State private var searchFilter: SearchFilter = .all
    @AppStorage(AppearanceSettings.appThemeKey)
    private var appThemeRaw = AppThemeMode.dark.rawValue

    private var theme: AppTheme { .current(appThemeRaw) }

    private var filtered: Array<TrackItem> {
        query.isEmpty ? engine.allTracks : engine.allTracks.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.artist.localizedCaseInsensitiveContains(query)
                || $0.albumTitle.localizedCaseInsensitiveContains(query)
        }
    }

    private var matchedAlbums: Array<MediaGroup> {
        guard !query.isEmpty else { return [] }
        return engine.albums.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    private var matchedPlaylists: Array<MediaGroup> {
        guard !query.isEmpty else { return [] }
        return engine.playlists.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.subtitle.localizedCaseInsensitiveContains(query)
        }
    }

    private var currentResultsEmpty: Bool {
        switch searchFilter {
        case .all:
            return filtered.isEmpty && matchedAlbums.isEmpty && matchedPlaylists.isEmpty
        case .songs:
            return filtered.isEmpty
        case .albums:
            return matchedAlbums.isEmpty
        case .playlists:
            return matchedPlaylists.isEmpty
        }
    }

    private var noMatchLine: String {
        switch searchFilter {
        case .all:
            return "Nothing matches \u{201C}\(query)\u{201D}."
        case .songs:
            return "No songs match \u{201C}\(query)\u{201D}."
        case .albums:
            return "No albums match \u{201C}\(query)\u{201D}."
        case .playlists:
            return "No playlists match \u{201C}\(query)\u{201D}."
        }
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 14) {
                // iOS 27-style prominent search field with a clear button.
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(theme.secondaryText)
                    TextField("Artists, Albums, and Songs", text: $query)
                        .font(.system(size: 16))
                        .foregroundColor(theme.primaryText)
                        .tint(theme.accent)
                        .accessibilityLabel("Search library")
                    if !query.isEmpty {
                        Button(action: { query = "" }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundColor(theme.tertiaryText)
                        }
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(theme.fieldFill)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                if query.isEmpty {
                    browseGrid
                } else {
                    filterPills

                    if currentResultsEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "music.note")
                                .font(.system(size: 30))
                                .foregroundColor(theme.tertiaryText)
                            Text("No Results")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundColor(theme.primaryText)
                            Text(noMatchLine)
                                .font(.subheadline)
                                .foregroundColor(theme.secondaryText)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                    } else {
                        ScrollView(showsIndicators: false) {
                            resultsList
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.gutter)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - Empty state: browse the library by album

    private var browseGrid: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Browse Your Library")
                    // Donor BrowseFont.headline (title2 bold).
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(theme.primaryText)
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 12),
                        GridItem(.flexible(), spacing: 12),
                    ],
                    spacing: 14
                ) {
                    ForEach(engine.albums) { album in
                        Button(action: { query = album.title }) {
                            GroupCardView(group: album, width: 138)
                        }
                        .accessibilityLabel("Search album \(album.title)")
                    }
                }
            }
            .padding(.bottom, 150)
        }
    }

    // MARK: - Filter pills (donor SearchFilterPills)

    private var filterPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SearchFilter.allCases) { entry in
                    let selected = entry == searchFilter
                    Button(action: { searchFilter = entry }) {
                        Text(entry.label)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                            .foregroundColor(selected ? theme.background : theme.primaryText)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                selected ? theme.primaryText : theme.controlFill,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
                }
            }
            .padding(.vertical, 6)
        }
    }

    // MARK: - Results

    @ViewBuilder
    private var resultsList: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            switch searchFilter {
            case .all:
                let top = filtered.first
                if let top = top {
                    topResultCard(top)
                }
                let songRows = top != nil ? Array(filtered.dropFirst()) : filtered
                if !songRows.isEmpty {
                    sectionHeader("Songs")
                    songsSection(songRows)
                }
                groupSection("Albums", groups: matchedAlbums, kind: "Album")
                groupSection("Playlists", groups: matchedPlaylists, kind: "Playlist")
            case .songs:
                songsSection(filtered)
            case .albums:
                groupSection("Albums", groups: matchedAlbums, kind: "Album")
            case .playlists:
                groupSection("Playlists", groups: matchedPlaylists, kind: "Playlist")
            }
        }
        .padding(.bottom, 150)
    }

    /// Donor BrowseFont.titleSmall over a section's rows.
    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(theme.primaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 16)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }

    private func songsSection(_ tracks: Array<TrackItem>) -> some View {
        ForEach(tracks) { track in
            AppleMusicTrackRow(
                track: track,
                isCurrent: engine.currentTrack?.id == track.id,
                theme: theme
            )
            .onTapGesture {
                // Play in place: the sheet/screen stays, the mini bar rises.
                engine.play(track: track, context: filtered)
            }
            Divider().background(theme.divider).padding(.leading, 62)
        }
    }

    @ViewBuilder
    private func groupSection(_ title: String, groups: Array<MediaGroup>, kind: String) -> some View {
        if !groups.isEmpty {
            sectionHeader(title)
            ForEach(groups) { group in
                NavigationLink(destination: GroupDetailView(group: group, engine: engine)) {
                    groupResultRow(group, kind: kind)
                }
                .buttonStyle(.plain)
                Divider().background(theme.divider).padding(.leading, 62)
            }
        }
    }

    /// Donor BrowseResultRow: 48pt art, title 16 semibold, subtitle 15 —
    /// tapping opens the group's sheet.
    private func groupResultRow(_ group: MediaGroup, kind: String) -> some View {
        HStack(spacing: 12) {
            ArtView(track: group.artworkTrack, size: 48, radius: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(group.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                    .lineLimit(1)
                Text(group.subtitle.isEmpty ? kind : group.subtitle)
                    .font(.system(size: 15))
                    .foregroundColor(theme.secondaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// Donor TopResultCard: the promoted hit with outlined Play / Album.
    private func topResultCard(_ track: TrackItem) -> some View {
        let album = engine.albums.first { $0.title == track.albumTitle }
        return VStack(alignment: .leading, spacing: 0) {
            Text("Top Result")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(theme.primaryText)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 14) {
                ArtView(track: track, size: 72, radius: 10)
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(theme.primaryText)
                        .lineLimit(2)
                    Text(track.artist)
                        .font(.system(size: 15))
                        .foregroundColor(theme.secondaryText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, 10)
            HStack(spacing: 10) {
                Button(action: {
                    engine.play(track: track, context: filtered)
                }) {
                    Label("Play", systemImage: "play.fill")
                }
                .buttonStyle(OutlinedActionButtonStyle(stroke: theme.secondaryText, label: theme.primaryText))
                if let album = album {
                    NavigationLink(destination: GroupDetailView(group: album, engine: engine)) {
                        Label("Album", systemImage: "square.stack")
                    }
                    .buttonStyle(OutlinedActionButtonStyle(stroke: theme.secondaryText, label: theme.primaryText))
                }
            }
            .padding(.top, 12)
        }
        .padding(.top, 18)
        .padding(.bottom, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            engine.play(track: track, context: filtered)
        }
    }
}

/// Donor OutlinedButtonStyle: a capsule outline around icon and label,
/// dimming while pressed.
private struct OutlinedActionButtonStyle: ButtonStyle {
    var stroke: Color
    var label: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(label)
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .overlay(Capsule().strokeBorder(stroke.opacity(0.5), lineWidth: 1))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
