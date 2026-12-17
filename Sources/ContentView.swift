import SwiftUI
import MediaPlayer
import UIKit

enum PrismTab: String, CaseIterable {
    case library = "Library"
    case search = "Search"
    var icon: String { self == .library ? "music.square.stack.fill" : "magnifyingglass" }
}

enum LibraryPage: String, Identifiable {
    case playlists = "Playlists"
    case albums = "Albums"
    case songs = "Songs"
    var id: String { rawValue }
}

extension Color {
    static let appleMusicRed = Color(red: 0.98, green: 0.18, blue: 0.28)
}

/// Which library sheet the root presents (one at a time). Browse categories
/// and group detail share a single slot — competing sheet hosts in the same
/// hierarchy were causing an open/close loop on album sheets.
private enum LibrarySheetItem: Identifiable {
    case category(LibraryPage)
    case group(MediaGroup)

    var id: String {
        switch self {
        case .category(let page): return "category_\(page.rawValue)"
        case .group(let group): return "group_\(group.id)"
        }
    }
}

struct ContentView: View {
    @StateObject private var engine = MusicEngine()
    @Environment(\.openURL) private var openURL
    @State private var tab: PrismTab = .library
    @State private var query = ""
    @State private var searchFilter: SearchFilter = .all
    @State private var showPlayer = false
    @State private var showSettings = false
    @State private var librarySheet: LibrarySheetItem?

    @AppStorage(AppearanceSettings.appThemeKey)
    private var appThemeRaw = AppThemeMode.dark.rawValue
    @AppStorage(AppearanceSettings.amoledKey)
    private var amoled = false

    private var theme: AppTheme { .current(appThemeRaw, amoled: amoled) }

    var filtered: Array<TrackItem> {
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

    var body: some View {
        ZStack(alignment: .bottom) {
            theme.background.ignoresSafeArea()

            // Artwork-tinted backdrop only belongs to the dark chrome; the
            // light theme stays clean white (Musyonchez style).
            if theme.mode == .dark, let img = engine.nowPlayingArtwork {
                GeometryReader { g in
                    Image(uiImage: img).resizable().scaledToFill()
                        .frame(width: g.size.width, height: g.size.height)
                        .blur(radius: 85).opacity(0.26).clipped()
                }.ignoresSafeArea()
            }

            // Main content — hosts the library-category sheet.
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(tab.rawValue)
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(theme.primaryText)
                    Spacer()
                    Button(action: { engine.loadLibrary() }) {
                        Group {
                            if engine.isLoadingLibrary {
                                ProgressView().tint(theme.accent)
                            } else {
                                Image(systemName: "arrow.clockwise").font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(theme.accent)
                            }
                        }
                        .padding(9).background(.ultraThinMaterial).clipShape(Circle())
                    }
                    .accessibilityLabel("Refresh library")
                    .disabled(engine.isLoadingLibrary)
                    Button(action: { showSettings = true }) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(theme.primaryText)
                            .padding(9)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                    }
                    .accessibilityLabel("Settings")
                    .sheet(isPresented: $showSettings) {
                        SettingsSheet()
                    }
                }.padding(.top, 10)

                if !engine.isAuthorized {
                    VStack(spacing: 14) {
                        Image(systemName: "music.note").font(.system(size: 42)).foregroundColor(theme.accent)
                        Text("Allow Apple Music Access")
                            .font(.headline).foregroundColor(theme.primaryText)
                        Text(engine.permissionDenied
                             ? "Prism 27 needs permission to read your Apple Music library. Enable it in Settings to continue."
                             : "Your songs, albums, and playlists are read on-device and never leave your iPhone.")
                            .font(.subheadline)
                            .foregroundColor(theme.secondaryText)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        if engine.permissionDenied {
                            // A second permission request would return
                            // immediately without prompting, so send the user
                            // to Settings instead of showing a dead button.
                            Button("Open Settings") {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    openURL(url)
                                }
                            }
                            .font(.subheadline.bold()).padding(.horizontal, 22).padding(.vertical, 10)
                            .background(theme.accent).foregroundColor(.white).clipShape(Capsule())
                        } else {
                            Button("Connect Library") { engine.requestAuthorization() }
                                .font(.subheadline.bold()).padding(.horizontal, 22).padding(.vertical, 10)
                                .background(theme.accent).foregroundColor(.white).clipShape(Capsule())
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if tab == .library {
                    if engine.isLoadingLibrary && engine.allTracks.isEmpty {
                        VStack(spacing: 12) {
                            ProgressView().tint(theme.accent)
                            Text("Loading your library…")
                                .font(.subheadline).foregroundColor(theme.secondaryText)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        libraryHome
                    }
                } else {
                    searchTab
                }
            }.padding(.horizontal, 16)
            // Single sheet host for the whole library flow (see
            // LibrarySheetItem) — sequential category → group handoff.
            .sheet(item: $librarySheet) { item in
                switch item {
                case .category(let page):
                    LibraryCategorySheet(page: page, engine: engine, showPlayer: $showPlayer) { grp in
                        // Dismiss the category sheet first, then present the
                        // group sheet once the dismissal has settled.
                        librarySheet = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            librarySheet = .group(grp)
                        }
                    }
                case .group(let grp):
                    GroupDetailSheet(group: grp, engine: engine, showPlayer: $showPlayer)
                }
            }

            bottomBars
        }
        // iOS 27 stacked-card feel: the app scales back behind the player
        // (AppleMusicStylePlayer's window-stack effect, adapted to SwiftUI).
        .scaleEffect(showPlayer ? 0.92 : 1)
        .clipShape(RoundedRectangle(cornerRadius: showPlayer ? 22 : 0, style: .continuous))
        .animation(.spring(response: 0.3, dampingFraction: 0.95), value: showPlayer)
        .preferredColorScheme(theme.preferredColorScheme)
        .alert("Playback", isPresented: Binding(
            get: { engine.playbackErrorMessage != nil },
            set: { present in if !present { engine.playbackErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(engine.playbackErrorMessage ?? "")
        }
    }

    // MARK: - Library home (Apple Music-style shelves)

    private var libraryHome: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                if engine.allTracks.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "music.note.list").font(.system(size: 34)).foregroundColor(theme.accent)
                        Text("No Songs Found").font(.system(size: 18, weight: .semibold)).foregroundColor(theme.primaryText)
                        Text("Add music to your Apple Music library to see it here.")
                            .font(.subheadline).foregroundColor(theme.secondaryText)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
                } else {
                    if !engine.albums.isEmpty {
                        LibraryShelf(title: "Recently Added") {
                            ForEach(engine.albums) { al in
                                GroupCardView(group: al, width: 132)
                                    .onTapGesture { librarySheet = .group(al) }
                            }
                        }
                    }
                    if !engine.playlists.isEmpty {
                        LibraryShelf(title: "Playlists") {
                            ForEach(engine.playlists) { pl in
                                GroupCardView(group: pl, width: 132)
                                    .onTapGesture { librarySheet = .group(pl) }
                            }
                        }
                    }

                    // Full lists live behind browse rows.
                    VStack(spacing: 0) {
                        LibMenuRow(icon: "music.note.list", title: "Playlists", count: engine.playlists.count) {
                            librarySheet = .category(.playlists)
                        }
                        Divider().background(theme.divider).padding(.leading, 40)
                        LibMenuRow(icon: "square.stack.fill", title: "Albums", count: engine.albums.count) {
                            librarySheet = .category(.albums)
                        }
                        Divider().background(theme.divider).padding(.leading, 40)
                        LibMenuRow(icon: "music.note", title: "Songs", count: engine.allTracks.count) {
                            librarySheet = .category(.songs)
                        }
                    }
                }
            }.padding(.bottom, 150)
        }
    }

    // MARK: - Search

    private var searchTab: some View {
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
                // Empty state: browse the library by album — tapping one
                // searches its tracks (Apple Music's browse grid, wired to
                // a local library).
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
            } else {
                // Donor filter tabs: squarish pills, the selected one inverted.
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
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Search results (donor SearchScreen content)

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

    /// Donor SearchFilterPills: horizontal squarish pills, selected inverted
    /// (primary fill, background text) — themed for light and dark.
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
            .onTapGesture { engine.play(track: track, context: filtered); showPlayer = true }
            Divider().background(theme.divider).padding(.leading, 62)
        }
    }

    @ViewBuilder
    private func groupSection(_ title: String, groups: Array<MediaGroup>, kind: String) -> some View {
        if !groups.isEmpty {
            sectionHeader(title)
            ForEach(groups) { group in
                groupResultRow(group, kind: kind)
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
        .onTapGesture { librarySheet = .group(group) }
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
                    showPlayer = true
                }) {
                    Label("Play", systemImage: "play.fill")
                }
                .buttonStyle(OutlinedActionButtonStyle(stroke: theme.secondaryText, label: theme.primaryText))
                if let album = album {
                    Button(action: { librarySheet = .group(album) }) {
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
            showPlayer = true
        }
    }

    // MARK: - Mini player bar + tab bar

    private var bottomBars: some View {
        VStack(spacing: 10) {
            if let track = engine.currentTrack {
                VStack(spacing: 0) {
                    HStack(spacing: 11) {
                        ArtView(track: track, size: 40, radius: 8)
                        VStack(alignment: .leading, spacing: 1) {
                            MarqueeText(
                                text: track.title,
                                font: .system(size: 14, weight: .semibold),
                                color: theme.primaryText,
                                height: 18
                            )
                            MarqueeText(
                                text: track.artist,
                                font: .system(size: 12),
                                color: theme.secondaryText,
                                height: 16
                            )
                        }
                        Spacer(minLength: 8)
                        Button(action: { engine.togglePlayPause() }) {
                            Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundColor(theme.primaryText).frame(width: 34, height: 34)
                        }
                        .accessibilityLabel(engine.isPlaying ? "Pause" : "Play")
                        Button(action: { engine.nextTrack() }) {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(theme.primaryText).frame(width: 30, height: 34)
                        }
                    .accessibilityLabel("Next track")
                }
                .buttonStyle(PressableIconButtonStyle())
                .padding(.horizontal, 12).padding(.vertical, 7)
                    // Duration bar: playback progress along the bottom edge
                    // of the now-playing bar (elapsed / total track time).
                    miniProgressLine(track: track)
                }
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
                .contentShape(Rectangle())
                .onTapGesture { showPlayer = true }
            }

            HStack(spacing: 8) {
                ForEach(PrismTab.allCases, id: \.self) { item in
                    Button(action: { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { tab = item } }) {
                        HStack(spacing: 6) {
                            Image(systemName: item.icon).font(.system(size: 16, weight: .semibold))
                            Text(item.rawValue).font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundColor(tab == item ? theme.accent : theme.secondaryText)
                        .padding(.vertical, 10).padding(.horizontal, 20)
                        .background(tab == item ? theme.controlFill : Color.clear)
                        .clipShape(Capsule())
                    }
                }
            }
            .padding(5).background(.ultraThinMaterial).clipShape(Capsule())
            .overlay(Capsule().stroke(theme.stroke, lineWidth: 0.8))
            .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
        }.padding(.horizontal, 14).padding(.bottom, 8)
        // Full-page player (not a sheet): its own page with no card
        // edge; the drag handle inside closes it.
        .fullScreenCover(isPresented: $showPlayer) {
            FullNowPlayingView(engine: engine)
        }
    }

    /// Thin duration bar pinned to the bottom edge of the now-playing bar:
    /// accent-colored fill = elapsed fraction of the current track.
    private func miniProgressLine(track: TrackItem) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Color.white.opacity(0.16)
                theme.accent
                    .frame(width: geo.size.width * miniProgress(track))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }

    private func miniProgress(_ track: TrackItem) -> CGFloat {
        guard track.duration > 0 else { return 0 }
        return CGFloat(min(max(engine.currentTime / track.duration, 0), 1))
    }
}

// MARK: - Horizontal shelf (Apple Music-style section)

/// A titled, horizontally scrolling row of cards — the home structure the
/// user picked from Apple Music / Musyonchez. Cards are 132pt so ~2.3 fit
/// on a 4-inch screen, with the next card peeking to signal the scroll.
struct LibraryShelf<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @AppStorage(AppearanceSettings.appThemeKey)
    private var appThemeRaw = AppThemeMode.dark.rawValue

    private var theme: AppTheme { .current(appThemeRaw) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                // Donor BrowseFont.headline (title2 bold).
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(theme.primaryText)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    content
                }
                .padding(.trailing, 8)
            }
        }
    }
}

/// Donor SearchFilter: the squarish pill row under the search field.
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
