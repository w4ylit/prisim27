import QuartzCore
import SwiftUI
import Perception

/// Search over the local library **and** YouTube Music, in that order: local
/// results appear instantly, remote ones fill in underneath once typing pauses.
/// Nothing here blocks the library — a dead network leaves the local half intact.
struct SearchScreen: View {
    enum Scope: String, CaseIterable, Identifiable {
        case all, songs, albums, artists, playlists, videos

        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LocalLibrary
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @State private var query = ""
    @State private var scope: Scope = .all
    @StateObject private var streaming = StreamingSearch()
    @StateObject private var cache = StreamCache.shared

    private var trimmed: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var songs: [Track] {
        guard !trimmed.isEmpty else { return [] }
        return library.tracks.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed)
                || $0.artistKey.localizedCaseInsensitiveContains(trimmed)
                || $0.albumKey.localizedCaseInsensitiveContains(trimmed)
        }
    }

    private var albums: [TrackGroup] {
        guard !trimmed.isEmpty else { return [] }
        return library.albums.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }

    private var artists: [TrackGroup] {
        guard !trimmed.isEmpty else { return [] }
        return library.artists.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }

    /// The "No results" note only when the search has finished and nothing is on screen, including
    /// YouTube Music's top card. It used to ignore the card, so a query with a top result showed the
    /// note above it.
    private var showsNothingAtAll: Bool {
        isEmptyResult && streaming.results.isEmpty && streaming.top == nil && streaming.state == .loaded
    }

    private var isEmptyResult: Bool {
        switch scope {
        case .all: return songs.isEmpty && albums.isEmpty && artists.isEmpty
        case .songs: return songs.isEmpty
        case .albums: return albums.isEmpty
        case .artists: return artists.isEmpty
        // Playlists come from YouTube Music only; the local library has none.
        case .playlists: return true
        // Videos come from YouTube Music's own search only, as playlists do.
        case .videos: return true
        }
    }

    var body: some View {
        WithPerceptionTracking {
            NavigationView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center) {
                        Text("Search")
                            .font(Theme.display(30))
                            .foregroundColor(Theme.textPrimary)
                        Spacer(minLength: 0)
                        SettingsGear(size: 30)
                    }
                    .padding(.top, 4)
                    .background(PendingPageLink(tab: .search))

                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(Theme.textTertiary)
                        TextField("Songs, albums, artists", text: $query)
                            .font(Theme.body(15))
                            .foregroundColor(Theme.textPrimary)
                            .accentColor(Theme.accent)
                            .disableAutocorrection(true)
                        if !query.isEmpty {
                            Button(action: { query = "" }) {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundColor(Theme.textTertiary)
                            }
                            .accessibilityLabel("Clear search")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .panel(radius: 14, fill: Theme.panel)

                    if !trimmed.isEmpty {
                        scopePills
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    ScrollView(showsIndicators: false) {
                        ListStack(alignment: .leading, spacing: 14) {
                            if trimmed.isEmpty {
                                EmptyNote(
                                    icon: "magnifyingglass",
                                    title: "Search your music",
                                    message: "Titles, artists and albums in the local library."
                                )
                            } else if showsNothingAtAll {
                                EmptyNote(
                                    icon: "music.note",
                                    title: "No results",
                                    message: "Nothing matches \u{201C}\(trimmed)\u{201D}."
                                )
                            } else {
                                if (scope == .all || scope == .songs) && !songs.isEmpty {
                                    SectionLabel(text: "Songs")
                                    ForEach(songs) { track in
                                        Button(action: { player.play(track, in: songs) }) {
                                            TrackRow(track: track, isCurrent: player.current?.id == track.id)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                if (scope == .all || scope == .albums) && !albums.isEmpty {
                                    SectionLabel(text: "Albums")
                                    ForEach(albums) { album in
                                        NavigationLink(destination: AlbumDetailScreen(group: album)) {
                                            groupRow(album, symbol: "square.stack")
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                if (scope == .all || scope == .artists) && !artists.isEmpty {
                                    SectionLabel(text: "Artists")
                                    ForEach(artists) { artist in
                                        NavigationLink(destination: AlbumDetailScreen(group: artist)) {
                                            groupRow(artist, symbol: "person")
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            // YouTube Music's own answer to the query, above its list.
                            if !trimmed.isEmpty, let top = streaming.top {
                                SectionLabel(text: "Top result")
                                topCard(top)
                            }

                            // YouTube Music, always searched: a local library is
                            // never the whole answer to a query.
                            if !trimmed.isEmpty {
                                remoteSection
                            }
                        }
                        .reportsScrollDepth(.search)
                        .animation(Motion.standard, value: streaming.results.count)
                    }
                    .bottomContentInset()
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.86), value: trimmed.isEmpty)
                .padding(.horizontal, Theme.gutter)
                .padding(.top, 4)
                .background(Theme.background.ignoresSafeArea())
                .navigationBarHidden(true)
                .keepsSwipeBack()
                .onChange(of: query) { _ in refreshSearch() }
                // Changing the scope is a different search, not a different filter over the
                // songs list: it is sent to YouTube Music, and the list is asked for again.
                .onChange(of: scope) { _ in refreshSearch() }
                // A sign-in or sign-out changes what the search answers with, so the same query is asked again.
                .onReceive(YouTubeSession.shared.$generation.dropFirst()) { _ in refreshSearch() }
            }
            .navigationViewStyle(.stack)
    
        }
    }

    /// The remote half. Tapping a row downloads it (once) and hands it to the
    /// same engine as a local file, so streaming and offline are one path.
    @ViewBuilder
    private var remoteSection: some View {
        switch streaming.state {
        case .failed(let message):
            SectionLabel(text: "YouTube Music")
            Text(message)
                .font(Theme.body(12))
                .foregroundColor(Theme.accent)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
        default:
            if !streaming.results.isEmpty {
                HStack(spacing: 6) {
                    SectionLabel(text: "YouTube Music")
                    Text(Fmt.count(streaming.results.count, "result"))
                        .font(Theme.micro(9))
                        .foregroundColor(Theme.textTertiary)
                }
                ForEach(streaming.results) { item in
                    remoteRow(item)
                }
                if let error = cache.lastError {
                    Text(error)
                        .font(Theme.mono(9))
                        .foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("From YouTube Music. A song is matched and saved the first time you play it.")
                    .font(Theme.micro(11))
                    .foregroundColor(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            } else if streaming.state == .loading {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.7)
                    Text("Searching YouTube Music…")
                        .font(Theme.body(12))
                        .foregroundColor(Theme.textTertiary)
                }
                .padding(.top, 10)
            }
        }
    }

    // MARK: - Catalogue rows

    /// A song plays; an album, artist or playlist opens. Same row, two behaviours, decided
    /// by what YouTube Music said the thing was.
    @ViewBuilder
    private func remoteRow(_ item: RemoteSearchItem) -> some View {
        if let track = item.track {
            Button {
                play(track)
            } label: {
                RemoteTrackRow(track: track, isBusy: cache.isBusy(track.id))
            }
            .buttonStyle(.plain)
            .disabled(cache.isBusy(track.id))
            .opacity(cache.isBusy(track.id) ? 0.6 : 1)
            .remoteSongMenu(track)
        } else if let browseID = item.browseID {
            NavigationLink(destination: RemoteDestination(title: item.title, browseID: browseID)) {
                catalogueRow(item)
            }
            .buttonStyle(.plain)
            .collectionMenu(browseID: browseID, title: item.title)
        }
    }

    private func catalogueRow(_ item: RemoteSearchItem) -> some View {
        HStack(spacing: 12) {
            RemoteArtwork(url: item.artworkURL, size: 44, radius: item.kind == .artist ? 22 : 8)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(Theme.title(15))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
                Text(item.subtitle.isEmpty ? item.kind.rawValue.capitalized : item.subtitle)
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Theme.textTertiary)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }

    // MARK: - What the scope asks for

    private var remoteFilter: String? {
        switch scope {
        case .all: return nil
        case .songs: return InnerTube.songsFilter
        case .albums: return InnerTube.albumFilter
        case .artists: return InnerTube.artistFilter
        // No playlist filter is known; the kind below narrows the unfiltered answer to playlists.
        case .playlists: return nil
        case .videos: return InnerTube.videosFilter
        }
    }

    private var remoteKind: RemoteKind? {
        switch scope {
        case .all: return nil
        case .songs: return .song
        case .albums: return .album
        case .artists: return .artist
        case .playlists: return .playlist
        case .videos: return .video
        }
    }

    private func refreshSearch() {
        streaming.update(
            query: query,
            filter: remoteFilter,
            kind: remoteKind,
            // The card is the answer to "All". In a scope it would be the one thing that
            // is not what was asked for.
            wantsTop: scope == .all
        )
    }

    /// The player opens on the tap, not on the first sound. Resolving a remote
    /// track is a match, a stream URL and a download; sitting on a search row
    /// for that long reads as broken, so the player is shown straight away with
    /// the metadata and a spinner, and fills in when the audio exists.
    private func play(_ remote: RemoteTrack) {
        player.prepare(cache.placeholder(for: remote))
        app.showPlayer = true
        // `RemoteAutoplay` resolves the audio and then primes what follows from
        // YouTube Music's own queue.
        Task { await RemoteAutoplay.shared.begin(remote, player: player) }
    }

    /// One card, two behaviours: an artist or an album opens its page, a song plays. That
    /// is the whole difference between the card and a row, and it is why the card is worth
    /// the extra request.
    @ViewBuilder
    private func topCard(_ result: YouTubeTopResult) -> some View {
        if let browseID = result.browseID {
            NavigationLink(destination: RemoteDestination(title: result.title, browseID: browseID)) {
                topCardBody(result, showsChevron: true)
            }
            .buttonStyle(.plain)
            .collectionMenu(browseID: browseID, title: result.title)
        } else if let videoID = result.videoID {
            Button {
                play(RemoteTrack(
                    id: videoID,
                    title: result.title,
                    // The artist alone: the kind ("Song", "Video") is not a name to search by.
                    artist: result.artist,
                    album: result.album,
                    duration: 0,
                    artworkURL: result.artworkURL
                ))
            } label: {
                topCardBody(result, showsChevron: false)
            }
            .buttonStyle(.plain)
        }
    }

    private func topCardBody(_ result: YouTubeTopResult, showsChevron: Bool) -> some View {
        HStack(spacing: 12) {
            RemoteArtwork(url: result.artworkURL, size: 64, radius: 10)
            VStack(alignment: .leading, spacing: 3) {
                Text(result.title)
                    .font(Theme.title(16))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
                if !result.subtitle.isEmpty {
                    Text(result.subtitle)
                        .font(Theme.body(12))
                        .foregroundColor(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.textTertiary)
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private var scopePills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Scope.allCases.filter { $0 != .videos || PortSwitches.shared.swiftyTube }) { entry in
                    let selected = entry == scope
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { scope = entry }
                    } label: {
                        Text(entry.title)
                            .font(Theme.detail(13))
                            .foregroundColor(selected ? Color.white : Theme.textSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(selected ? Theme.accent : Theme.panel)
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(selected ? Color.clear : Theme.edge, lineWidth: 1)
                            )
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private func groupRow(_ group: TrackGroup, symbol: String) -> some View {
        HStack(spacing: 12) {
            ArtworkView(image: group.artwork, size: 44, radius: symbol == "person" ? 22 : 8)
            VStack(alignment: .leading, spacing: 3) {
                Text(group.title)
                    .font(Theme.title(15))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
                Text(group.subtitle)
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Theme.textTertiary)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}
