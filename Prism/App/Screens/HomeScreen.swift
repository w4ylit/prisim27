import SwiftUI
import UIKit
import Perception

/// Home: the two big actions, the listening numbers, and the shelves — the
/// Crest home shape, fitted to 320×568.
struct HomeScreen: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LocalLibrary
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @EnvironmentObject private var network: NetworkStatus
    @ObservedObject private var feed = HomeFeed.shared
    @EnvironmentObject private var session: YouTubeSession
    @ObservedObject private var log = PlayLog.shared
    /// BitChord's Recents toggle: four-track columns (true) or big cards (false), remembered.
    @AppStorage("prism.home.recentsList") private var recentsList = true

    /// The local sections are computed once, not on every render: a daily selection from a
    /// library of thousands is a sort, and the body redraws whenever the feed or the clock does.
    @State private var dailyPicks: [Track] = []
    @State private var mostPlayed: [Track] = []
    @State private var speedDialGroups: [TrackGroup] = []
    @State private var artistGroups: [TrackGroup] = []
    @ObservedObject private var ratings = TrackRatings.shared
    @ObservedObject private var history = HistoryMixes.shared

    private var pinned: TrackGroup? {
        guard let key = app.pinnedAlbumKey else { return nil }
        return library.albums.first { $0.id == key }
    }

    private var recent: [Track] {
        app.recentlyPlayed(in: library.tracks)
    }

    /// Signed in the way Settings's Account page counts it (a saved sign-in the server has refused
    /// does not count).
    private var signedIn: Bool {
        (session.isSignedIn && session.verified != false) || YouTubeAuth.isSignedIn
    }

    /// The greeting the reference home opens with, from the phone's clock.
    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        if hour < 5 { return "Good night" }
        if hour < 12 { return "Good morning" }
        if hour < 17 { return "Good afternoon" }
        return "Good evening"
    }

    var body: some View {
        WithPerceptionTracking {
            NavigationView {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        // YouTube Music's Speed Dial when the feed has one, as Metrolist shows it; the
                        // album Speed Dial stays as the fallback until the feed arrives.
                        // BitChord's sign-in banner: while signed out, it opens the sign-in page.
                        if !signedIn {
                            SignInBanner()
                        }

                        if !feed.speedDial.isEmpty {
                            youTubeSpeedDial
                        } else if !speedDialGroups.isEmpty {
                            speedDial
                        }

                        if !dailyPicks.isEmpty {
                            fourRowPager(title: "Quick picks", tracks: dailyPicks)
                        }

                        if network.isOnline {
                            onlineHalf
                        }

                        // Where the mood chips were: the songs this phone's listener liked, as columns.
                        let liked = library.tracks.filter { ratings.isLiked($0) }
                        if !liked.isEmpty {
                            fourRowPager(title: "Liked songs", tracks: liked)
                        }

                        if let pinned {
                            ShelfTitle(text: "Pinned")
                            NavigationLink(destination: AlbumDetailScreen(group: pinned)) {
                                HStack(spacing: 12) {
                                    ArtworkView(image: pinned.artwork, size: 64, radius: 10)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(pinned.title)
                                            .font(Theme.title(16))
                                            .foregroundColor(Theme.textPrimary)
                                            .lineLimit(1)
                                        Text(pinned.subtitle)
                                            .font(Theme.body(13))
                                            .foregroundColor(Theme.textSecondary)
                                            .lineLimit(1)
                                        Text(Fmt.count(pinned.tracks.count, "track"))
                                            .font(Theme.micro(10))
                                            .letterSpacing(0.8)
                                            .foregroundColor(Theme.textTertiary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(Theme.textTertiary)
                                }
                                .padding(10)
                                .panel(radius: Theme.corner)
                            }
                            .buttonStyle(.plain)
                        }

                        if !recent.isEmpty {
                            HStack(alignment: .center, spacing: 8) {
                                ShelfTitle(text: "Listen again")
                                recentLayoutToggle
                            }
                            if recentsList {
                                recentColumns(recent)
                            } else {
                                recentShelf(recent)
                            }
                        }

                        if !library.albums.isEmpty {
                            ShelfTitle(text: "Albums")
                            albumShelf
                        }

                        if !artistGroups.isEmpty {
                            ShelfTitle(text: "Artists")
                            artistRail
                        }

                        if !mostPlayed.isEmpty {
                            fourRowPager(title: "Most played", tracks: mostPlayed)
                        }
                    }
                    .padding(.horizontal, Theme.gutter)
                }
                .bottomContentInset()
                .background(PendingPageLink(tab: .home))
                .background(Theme.background.ignoresSafeArea())
                // Pull down to ask YouTube Music again and re-read the account. It belongs on the
                // scroll view itself: on the navigation view around it, the pull did nothing.
                .refreshable { await feed.refreshNow() }
                // The system's large title and toolbar, as Trop's Home has them: the title scrolls
                // into the bar, and the two controls sit at the trailing edge.
                .navigationTitle(ShellTab.home.title)
                .navigationBarTitleDisplayMode(.large)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        // Refreshes the feed the same way pulling down does, for when the pull does not.
                        Button {
                            Task { await feed.refreshNow() }
                        } label: {
                            if feed.isLoading {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                        .disabled(feed.isLoading)
                        .accessibilityLabel("Refresh")
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            app.showSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                        }
                        .accessibilityLabel("Settings")
                    }
                }
            }
            .navigationViewStyle(.stack)
            // Without this the feed is never asked for, and Home shows only its
            // local shelves — which is exactly what "no cards" looked like.
            .onAppear {
                refreshLocalSections()
                if network.isOnline { feed.loadIfNeeded() }
                HistoryMixes.shared.refreshIfNeeded()
            }
            .onChange(of: library.tracks.count) { _ in refreshLocalSections() }
            .onChange(of: log.events.count) { _ in refreshLocalSections() }
            .onChange(of: network.isOnline) { online in
                if online { feed.loadIfNeeded() }
            }
            .onChange(of: session.isSignedIn) { signedIn in
                // The feed was fetched as somebody else. Asking again is the whole
                // point of signing in, and a personalised Home is the visible proof.
                Trace.mark("home: session \(signedIn ? "in" : "out"), refetching")
                feed.refresh()
            }
    
        }
    }

    // MARK: - The local half: speed dial, quick picks, artists, most played

    /// Ten albums in the order the phone last played them, then the rest of the library's.
    ///
    /// Computed from the library once per change, in `refreshLocalSections`. It used to be a
    /// property read by the body, and each read grouped the whole library again, once per recent
    /// track.
    private static func computeSpeedDial(recent: [Track], albums: [TrackGroup]) -> [TrackGroup] {
        let byID = Dictionary(uniqueKeysWithValues: albums.map { ($0.id, $0) })
        var seen = Set<String>()
        var ordered: [TrackGroup] = []
        for track in recent {
            guard let group = byID[track.albumKey], seen.insert(group.id).inserted else { continue }
            ordered.append(group)
        }
        for group in albums where seen.insert(group.id).inserted {
            ordered.append(group)
        }
        return Array(ordered.prefix(10))
    }

    /// Twenty tracks from the whole library, the same twenty all day. The order is a hash of the
    /// day and each file's path rather than a shuffle, because a shuffle would change every time
    /// the tab appeared, and a pick that moves under your thumb is not a pick.
    private static func computeDailyPicks(from tracks: [Track]) -> [Track] {
        let day = UInt64(Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0)
        func key(_ track: Track) -> UInt64 {
            var hash: UInt64 = 14_695_981_039_346_656_037 ^ day
            for byte in track.id.utf8 {
                hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211
            }
            return hash
        }
        return Array(tracks.sorted { key($0) < key($1) }.prefix(20))
    }

    /// The files the phone has played most, counted by what the play log recorded: a title and
    /// an artist, which is the only identity a play carries. Two files with the same title and
    /// artist are counted together, which is the honest reading of that record.
    private static func computeMostPlayed(from tracks: [Track], events: [PlayEvent]) -> [Track] {
        var counts: [String: Int] = [:]
        for event in events {
            counts[event.title + "\u{1}" + event.artist, default: 0] += 1
        }
        func plays(_ track: Track) -> Int {
            counts[track.title + "\u{1}" + track.artistKey] ?? 0
        }
        return Array(
            tracks
                .filter { plays($0) > 0 }
                .sorted { plays($0) > plays($1) }
                .prefix(20)
        )
    }

    private func refreshLocalSections() {
        let albums = library.albums
        dailyPicks = Self.computeDailyPicks(from: library.tracks)
        mostPlayed = Self.computeMostPlayed(from: library.tracks, events: log.events)
        speedDialGroups = Self.computeSpeedDial(
            recent: app.recentlyPlayed(in: library.tracks),
            albums: albums
        )
        artistGroups = Array(library.artists.prefix(12))
    }

    /// Ten albums in two rows of five, all on screen at once: a speed dial is a grid you can
    /// see, not a rail you scroll to find the tile you wanted.
    private var speedDial: some View {
        VStack(alignment: .leading, spacing: 8) {
            ShelfTitle(text: "Speed dial")
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5),
                spacing: 8
            ) {
                ForEach(speedDialGroups) { album in
                    NavigationLink(destination: AlbumDetailScreen(group: album)) {
                        SpeedDialTile(group: album)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// Up to twenty tracks as five columns of four rows, in a rail that moves one column at a
    /// time. The next column's edge shows at the right, as YouTube Music's rails do.
    private func fourRowPager(title: String, tracks: [Track]) -> some View {
        let rows = columns(of: tracks)
        return VStack(alignment: .leading, spacing: 8) {
            ShelfTitle(text: title)
            GeometryReader { geo in
                SnapColumnRail(
                    width: geo.size.width,
                    height: CGFloat(4 * 40 + 3 * 10),
                    columnCount: rows.count,
                    spacing: 14,
                    peek: 20
                ) { index in
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(rows[index]) { track in
                            pickRow(track, queue: tracks)
                        }
                    }
                }
            }
            .frame(height: CGFloat(4 * 40 + 3 * 10))
        }
    }

    private func columns(of tracks: [Track]) -> [[Track]] {
        stride(from: 0, to: min(tracks.count, 20), by: 4).map { start in
            Array(tracks[start..<min(start + 4, tracks.count, 20)])
        }
    }

    private func pickRow(_ track: Track, queue: [Track]) -> some View {
        Button {
            player.play(track, in: queue)
        } label: {
            HStack(spacing: 10) {
                ArtworkView(image: track.artwork, size: 40, radius: 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(Theme.body(13))
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(1)
                    Text(track.artistKey)
                        .font(Theme.micro(10))
                        .foregroundColor(Theme.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { TrackMenuItems(track: track) }
    }

    /// Circles, because an artist is a person, and each one opens the artist's page through the
    /// same lookup a credit does — the local library has no page of its own for a person.
    private var artistRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 16) {
                ForEach(artistGroups) { artist in
                    NavigationLink(
                        destination: LookupScreen(
                            request: PageRequest(title: artist.title, lookup: .artist(artist.title))
                        )
                    ) {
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

    // MARK: - "See all" (YouTube Music's own)

    /// A shelf's title. On New releases, where YouTube Music offers the whole list, the title opens it.
    @ViewBuilder
    private func shelfHeader(_ shelf: HomeShelf) -> some View {
        if HomeShelfOrder.allowsSeeAll(shelf), let browseID = shelf.moreBrowseID {
            NavigationLink(
                destination: ShelfPageScreen(title: shelf.title, browseID: browseID, params: shelf.moreParams)
            ) {
                HStack(spacing: 6) {
                    ShelfTitle(text: shelf.title)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.textTertiary)
                }
            }
            .buttonStyle(.plain)
        } else {
            ShelfTitle(text: shelf.title)
        }
    }

    // MARK: - Speed Dial and moods (YouTube Music's own, as Metrolist draws them)

    private static let tileWidth: CGFloat = 136
    private static let tileHeight: CGFloat = 52

    /// Six tiles to a page: two columns, three rows, paged sideways. A page is 280 points, so
    /// the next one shows at the edge on the smallest iPhone and says there is more.
    private var youTubeSpeedDial: some View {
        VStack(alignment: .leading, spacing: 8) {
            ShelfTitle(text: "Speed dial")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(speedDialPages.indices, id: \.self) { pageIndex in
                        let page = speedDialPages[pageIndex]
                        VStack(spacing: 8) {
                            ForEach(0..<3, id: \.self) { row in
                                HStack(spacing: 8) {
                                    ForEach(0..<2, id: \.self) { column in
                                        let index = row * 2 + column
                                        if index < page.count {
                                            speedDialTile(page[index])
                                        } else {
                                            Color.clear.frame(width: Self.tileWidth, height: Self.tileHeight)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var speedDialPages: [[HomeItem]] {
        let items = feed.speedDial
        return stride(from: 0, to: items.count, by: 6).map { start in
            Array(items[start..<min(start + 6, items.count)])
        }
    }

    @ViewBuilder
    private func speedDialTile(_ item: HomeItem) -> some View {
        if let browseID = item.browseID, item.videoID == nil {
            NavigationLink(destination: RemoteDestination(title: item.title, browseID: browseID)) {
                speedDialLabel(item)
            }
            .buttonStyle(RowPressStyle())
            .homeItemMenu(item)
        } else {
            Button {
                play(item)
            } label: {
                speedDialLabel(item)
            }
            .buttonStyle(RowPressStyle())
            .homeItemMenu(item)
        }
    }

    private func speedDialLabel(_ item: HomeItem) -> some View {
        HStack(spacing: 8) {
            RemoteArtwork(url: item.artworkURL, size: Self.tileHeight, radius: 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
                Text(item.subtitle)
                    .font(Theme.micro(10))
                    .foregroundColor(Theme.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.trailing, 6)
        .frame(width: Self.tileWidth, height: Self.tileHeight, alignment: .leading)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
    }

    // MARK: - The online half (YouTube Music's feed)

    /// The feed's own shelves, with the local library kept underneath rather than replaced.
    @ViewBuilder
    private var onlineHalf: some View {
        if let error = feed.error, feed.shelves.isEmpty {
            Button {
                feed.reload()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 11))
                    Text("Couldn't reach YouTube Music — tap to retry")
                        .font(Theme.body(12))
                        .lineLimit(2)
                }
                .foregroundColor(Theme.textSecondary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panel(radius: Theme.corner)
            }
            .buttonStyle(.plain)
        } else if feed.shelves.isEmpty, !feed.isLoading, feed.error == nil {
            Button {
                feed.reload()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 11))
                    Text("YouTube Music sent no shelves — tap to retry")
                        .font(Theme.body(12))
                        .lineLimit(2)
                }
                .foregroundColor(Theme.textSecondary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panel(radius: Theme.corner)
            }
            .buttonStyle(.plain)
        } else if feed.shelves.isEmpty, feed.isLoading {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.7)
                Text("Loading YouTube Music…")
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textTertiary)
            }
            .padding(.vertical, 6)
        }

        ForEach(Array(feed.shelves.enumerated()), id: \.element.id) { index, shelf in
            // A Group gives the conditional one view, so the transition and animation below attach to it.
            Group {
                if !shelf.items.isEmpty, shelf.items.allSatisfy({ $0.videoID != nil }) {
                    shelfColumns(shelf)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        shelfHeader(shelf)
                        shelfRow(shelf)
                    }
                }
            }
            // Shelves ease in as the feed arrives, instead of appearing all at once.
            .transition(.opacity.combined(with: .offset(y: 14)))
            .animation(.spring(response: 0.5, dampingFraction: 0.86), value: feed.shelves.count)

            // The day's history mixes sit among the shelves, spread through them, one after another.
            ForEach(mixes(after: index, of: feed.shelves.count), id: \.title) { mix in
                historyMixShelf(mix)
            }
        }

        // With no shelves from YouTube Music, the mixes still show, one after another.
        if feed.shelves.isEmpty {
            ForEach(history.mixes, id: \.title) { mix in
                historyMixShelf(mix)
            }
        }
    }

    /// The mixes that come after a shelf: spread evenly through the feed, so the first sits a third
    /// of the way down the shelves, the next two-thirds, and so on.
    private func mixes(after index: Int, of count: Int) -> [StoredMix] {
        let total = history.mixes.count
        guard total > 0, count > 0 else { return [] }
        return history.mixes.enumerated().compactMap { position, mix in
            let slot = (position + 1) * count / (total + 1) - 1
            return max(0, slot) == index ? mix : nil
        }
    }

    /// A day's mix, drawn as the artist page's Top songs shelf is: the title, a Play all pill, then
    /// columns of four rows with 56-point sleeves.
    private func historyMixShelf(_ mix: StoredMix) -> some View {
        let count = mix.songs.count
        let columns: [[Int]] = stride(from: 0, to: count, by: 4).map { start in
            Array(start..<min(start + 4, count))
        }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(mix.title)
                        .font(Theme.title(22))
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(2)
                    Text(mix.subtitle)
                        .font(Theme.micro(10))
                        .foregroundColor(Theme.textTertiary)
                }
                Spacer(minLength: 8)
                Button {
                    playMix(mix, from: 0)
                } label: {
                    Text("Play all")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.textPrimary)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(PressShrinkStyle())
            }

            GeometryReader { geo in
                SnapColumnRail(
                    width: geo.size.width,
                    height: CGFloat(4 * 56 + 3 * 12),
                    columnCount: columns.count,
                    peek: 28
                ) { column in
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(columns[column], id: \.self) { position in
                            historySongRow(mix, position)
                        }
                    }
                }
            }
            .frame(height: CGFloat(4 * 56 + 3 * 12))
        }
    }

    /// One song of a mix, in the Top songs row: the sleeve, then the title and the artist.
    private func historySongRow(_ mix: StoredMix, _ index: Int) -> some View {
        let item = mix.songs[index].homeItem
        return Button {
            playMix(mix, from: index)
        } label: {
            HStack(spacing: 12) {
                RemoteArtwork(url: item.artworkURL, size: 56, radius: 4)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(1)
                    Text(item.subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Theme.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(height: 56)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .homeItemMenu(item)
    }

    /// Plays a mix from one of its songs, and queues the rest of it after.
    private func playMix(_ mix: StoredMix, from index: Int) {
        let remotes = mix.songs.compactMap { $0.homeItem.remote }
        guard remotes.indices.contains(index) else { return }
        player.prepare(StreamCache.shared.placeholder(for: remotes[index]))
        app.showPlayer = true
        Task { await RemoteAutoplay.shared.play(remotes, startingAt: index, player: player) }
    }

    /// A shelf of songs as Quick picks draws them, under the shelf's own title.
    private func shelfColumns(_ shelf: HomeShelf) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            shelfHeader(shelf)
            columnRail(shelf.items)
        }
    }

    /// Songs under a plain title, in the same columns.
    private func songColumns(title: String, items: [HomeItem]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ShelfTitle(text: title)
            columnRail(items)
        }
    }

    /// Four rows to a column, the columns paged sideways, at most 20 songs.
    private func columnRail(_ items: [HomeItem]) -> some View {
        let columns = stride(from: 0, to: min(items.count, 20), by: 4).map { start in
            Array(items[start..<min(start + 4, items.count, 20)])
        }
        return GeometryReader { geo in
            SnapColumnRail(
                width: geo.size.width,
                height: CGFloat(4 * 56 + 3 * 12),
                columnCount: columns.count,
                peek: 28
            ) { index in
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(columns[index]) { item in
                        shelfSongRow(item)
                    }
                }
            }
        }
        .frame(height: CGFloat(4 * 56 + 3 * 12))
    }

    private func shelfSongRow(_ item: HomeItem) -> some View {
        Button {
            play(item)
        } label: {
            HStack(spacing: 12) {
                RemoteArtwork(url: item.artworkURL, size: 56, radius: 4)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(1)
                    Text(item.subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Theme.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(height: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .homeItemMenu(item)
    }

    private func shelfRow(_ shelf: HomeShelf) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(shelf.items) { item in
                    if let browseID = item.browseID, item.videoID == nil {
                        // An artist card and an album card come from the same shelf parser;
                        // the id decides which page it is.
                        NavigationLink(destination: RemoteDestination(title: item.title, browseID: browseID)) {
                            card(item)
                        }
                        .buttonStyle(RowPressStyle())
                        .homeItemMenu(item)
                    } else {
                        Button {
                            play(item)
                        } label: {
                            card(item)
                        }
                        .buttonStyle(RowPressStyle())
                        .homeItemMenu(item)
                    }
                }
            }
        }
    }

    private func card(_ item: HomeItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            RemoteArtwork(url: item.artworkURL, size: 104, radius: 8)
            Text(item.title)
                .font(Theme.body(12))
                .foregroundColor(Theme.textPrimary)
                .lineLimit(1)
            Text(item.subtitle)
                .font(Theme.micro(10))
                .foregroundColor(Theme.textTertiary)
                .lineLimit(1)
        }
        .frame(width: 104, alignment: .leading)
    }

    /// A song card starts playback through the same chain the search results use,
    /// so the queue fills itself from YouTube Music's own up-next.
    private func play(_ item: HomeItem) {
        guard let remote = item.remote else { return }
        player.prepare(StreamCache.shared.placeholder(for: remote))
        app.showPlayer = true
        Task { await RemoteAutoplay.shared.begin(remote, player: player) }
    }

    private func segmentOn(_ index: Int) -> Bool {
        let fraction = min(1, app.listeningSeconds / (10 * 3600))
        return Double(index) / 12.0 < fraction
    }

    /// BitChord's list layout: four tracks to a column, the columns paged sideways.
    private func recentColumns(_ items: [Track]) -> some View {
        let columns = stride(from: 0, to: items.count, by: 4).map { start in
            Array(items[start..<min(start + 4, items.count)])
        }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                    VStack(spacing: 0) {
                        ForEach(column) { track in
                            recentTrackRow(track, in: items)
                        }
                    }
                    .frame(width: (UIScreen.main.bounds.width - 2 * Theme.gutter) * 0.86, alignment: .top)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func recentTrackRow(_ track: Track, in items: [Track]) -> some View {
        Button {
            player.play(track, in: items)
        } label: {
            HStack(spacing: 12) {
                ArtworkView(image: track.artwork, size: 40, radius: 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(Theme.body(13))
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(1)
                    Text(track.artistKey)
                        .font(Theme.micro(10))
                        .foregroundColor(Theme.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { TrackMenuItems(track: track) }
    }

    private func recentShelf(_ items: [Track]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(items) { track in
                    Button(action: {
                        player.play(track, in: items)
                    }) {
                        VStack(alignment: .leading, spacing: 0) {
                            ArtworkView(image: track.artwork, size: 96, radius: 10)
                            Text(track.title)
                                .font(Theme.title(13))
                                .foregroundColor(Theme.textPrimary)
                                .lineLimit(1)
                                .padding(.top, 6)
                        }
                        .frame(width: 96, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { TrackMenuItems(track: track) }
                }
            }
            .padding(.vertical, 2)
        }
    }

    /// The button that flips Recents between its two layouts, as BitChord's heading does.
    private var recentLayoutToggle: some View {
        Button {
            recentsList.toggle()
        } label: {
            Image(systemName: recentsList ? "square.grid.2x2" : "list.bullet")
                .font(.system(size: 17, weight: .medium))
                .foregroundColor(Theme.textSecondary)
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(recentsList ? "Show as big cards" : "Show as a list")
    }

    private var albumShelf: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(library.albums) { album in
                    NavigationLink(destination: AlbumDetailScreen(group: album)) {
                        GroupCard(group: album, width: 132)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }
}

/// A record, as a page.
///
/// This was the last screen still built the old way — a centred thumbnail on a plain
/// background — while the artist page had become a full-bleed picture dissolving into black.
/// The owner's note was that the album view was broken and should look like the artist page,
/// and it does now, with the same component: the blurred sleeve dissolving into the record's
/// own colour, the small square of that sleeve, the name in bold, what the record is, and
/// whose it is with every credit its own link. The two keys are the same two keys — play and
/// mix on the right — with keeping the record where subscribing sits on an artist.
struct AlbumDetailScreen: View {
    let group: TrackGroup
    @EnvironmentObject private var app: AppState
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @EnvironmentObject private var downloads: DownloadStore

    @State private var hero: UIImage?
    @State private var accent: Color = Theme.accent
    /// Which row's facts are being shown, if any. The album's rows are drawn here rather than
    /// with `TrackRow`, so the long-press that opens the metadata sheet has to be wired here too.
    @State private var infoTrack: Track?
    /// The record's colour, or white when that colour is too dark to carry a dark glyph.
    private var keyTint: Color {
        PageAccent.isReadable(accent) ? accent : .white
    }

    /// The tail of the owner's line: what the record is and how many songs are on it. A local
    /// record has no release year to give, so it gives the two facts it has rather than none.
    private var factsTail: String {
        ["Album", Fmt.count(group.tracks.count, "song")].joined(separator: " · ")
    }

    private var credits: [String] {
        ArtistCredits.names(in: group.subtitle)
    }

    /// The hero is 340 points, so its facts and the bar share the range it gives.
    private var heroFade: (start: CGFloat, end: CGFloat) {
        StickyHeroMetrics.fadeRange(for: 340)
    }

    var body: some View {
        WithPerceptionTracking {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    StickyScrollTracker(space: "album")

                    StickyHero(image: hero, tint: accent, height: 340, space: "album", alignment: .top) {
                        facts
                            .padding(.top, 84)
                    }

                    controls
                        .padding(.horizontal, Theme.gutter)
                        .padding(.top, 16)

                    rows
                        .padding(.horizontal, Theme.gutter)
                        .padding(.top, 18)
                        // The sleeve's blur carries on down behind the songs, as it does behind the header.
                        .background(alignment: .top) { songsWash }
                }
            }
            .bottomContentInset()
            .background(Theme.background.ignoresSafeArea())
            .prismStickyHeader(
                title: group.title,
                subtitle: credits.first,
                space: "album",
                fadeStart: heroFade.start,
                fadeEnd: heroFade.end
            )
            .navigationBarHidden(true)
            .keepsSwipeBack()
            .onAppear(perform: loadHero)
    
        }
    }

    // MARK: - Header

    /// The record as the catalogue's own page draws one — square, sharp, centred over a blurred
    /// copy of itself, the name under it, then the credits — so an album looks the same whether
    /// it is on the phone or on YouTube Music.
    private var facts: some View {
        VStack(spacing: 12) {
            ArtworkView(image: group.artwork, size: 176, radius: 10)
                .shadow(color: .black.opacity(0.45), radius: 18, y: 10)

            Marquee(resetID: group.id, centred: true) {
                Text(group.title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
            }
            .frame(height: 27)
            .padding(.horizontal, 10)

            HStack(spacing: 5) {
                artistLinks
                if !credits.isEmpty {
                    Text("·")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(0.45))
                }
                Text(factsTail)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.62))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            // One centred line that shrinks to fit, the same as the other album page.
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    /// Every credit is its own link, for the same reason the player's are: one string is not
    /// one artist.
    @ViewBuilder
    private var artistLinks: some View {
        if !credits.isEmpty {
            HStack(spacing: 4) {
                ForEach(Array(credits.enumerated()), id: \.offset) { index, name in
                    if index > 0 {
                        Text(", ")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white.opacity(0.5))
                    }
                    NavigationLink(
                        destination: LookupScreen(
                            request: PageRequest(title: name, lookup: .artist(name))
                        )
                    ) {
                        Text(name)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Keys

    /// Centred, the way a record's own page arranges them: the key to keep it, play at the size
    /// a page gives it, mix, and the pin that used to live in a navigation bar this page no
    /// longer has.
    private var controls: some View {
        HStack(spacing: 18) {
            keepButton

            RoundIconButton(
                systemImage: "play.fill",
                size: 58,
                filled: true,
                tint: keyTint,
                accessibility: "Play"
            ) { player.playAll(group.tracks) }

            RoundIconButton(systemImage: "shuffle", size: 46, accessibility: "Mix") {
                player.playAll(group.tracks, shuffled: true)
            }

            RoundIconButton(
                systemImage: app.pinnedAlbumKey == group.id ? "pin.fill" : "pin",
                size: 46,
                accessibility: app.pinnedAlbumKey == group.id ? "Unpin" : "Pin"
            ) {
                app.pinnedAlbumKey = app.pinnedAlbumKey == group.id ? nil : group.id
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 58)
    }

    /// Keeping a record is the only way an offline app has anything to play, so the control
    /// sits where subscribing sits on an artist — and the owner asked for it to be the player's
    /// download key at page size: grey and turning while the record is being fetched, the
    /// record's own colour once the last song has landed.
    private var keepButton: some View {
        let kept = downloads.downloadedCount(in: group)
        let all = group.tracks.count
        let done = all > 0 && kept >= all
        return CollectionDownloadKey(
            saving: downloads.isBusy && !done,
            saved: done,
            tint: keyTint,
            size: 46
        ) {
            downloads.download(group.tracks)
        }
    }

    // MARK: - Rows

    private var rows: some View {
        ListStack(alignment: .leading, spacing: 0) {
            ShelfTitle(text: "Songs")
            ForEach(Array(group.tracks.enumerated()), id: \.element.id) { index, track in
                Button {
                    player.play(track, in: group.tracks)
                } label: {
                    // A record's own rows are numbered, not thumbnailed: ten copies of the same
                    // sleeve say nothing. The format and the length stay, because on this page
                    // they are facts about files this device holds.
                    HStack(spacing: 12) {
                        Text("\(index + 1)")
                            .font(Theme.mono(11))
                            .foregroundColor(
                                player.current?.id == track.id ? keyTint : Theme.textTertiary
                            )
                            .frame(width: 20, alignment: .center)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.title)
                                .font(Theme.title(15))
                                .foregroundColor(
                                    player.current?.id == track.id ? keyTint : Theme.textPrimary
                                )
                                .lineLimit(1)
                            Text(track.artistKey)
                                .font(Theme.body(12))
                                .foregroundColor(Theme.textSecondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        VStack(alignment: .trailing, spacing: 2) {
                            Text(track.format)
                                .font(Theme.micro(10))
                                .letterSpacing(0.8)
                                .foregroundColor(Theme.textSecondary)
                            Text(Fmt.time(track.duration))
                                .font(Theme.mono(10))
                                .foregroundColor(Theme.textTertiary)
                        }
                    }
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(player.current?.id == track.id ? keyTint.opacity(0.14) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    TrackMenuItems(track: track, onInfo: { infoTrack = track })
                }
                Divider().background(keyTint.opacity(0.22)).padding(.leading, 32)
            }
        }
        .sheet(item: $infoTrack) { track in
            SongInfoScreen(track: track)
        }
    }

    /// The blurred sleeve, behind the song list: it fades into the page colour at the foot, so the
    /// rows read against the record's colour and the page ends smoothly.
    @ViewBuilder
    private var songsWash: some View {
        if let hero {
            Image(uiImage: hero)
                .resizable()
                .scaledToFill()
                .overlay(
                    LinearGradient(
                        colors: [Color.black.opacity(0.25), Theme.background.opacity(0.95)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .clipped()
        }
    }

    // MARK: - Data

    /// The blurred sleeve and the page's colour from one file. `BlurredArt` caches by key, so
    /// coming back to a record costs nothing.
    private func loadHero() {
        guard let data = group.tracks.first?.artworkData else { return }
        if let colour = PageAccent.color(for: data, key: group.id) { accent = colour }
        hero = PageArtwork.blurred(data, key: "album:" + group.id, radius: 40)
    }
}

/// One album on the speed dial: the sleeve, square, with its name on a shadow at the foot.
private struct SpeedDialTile: View {
    let group: TrackGroup

    var body: some View {
        WithPerceptionTracking {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay(
                    Group {
                        if let image = group.artwork {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Theme.panel
                                .overlay(
                                    Image(systemName: "opticaldisc")
                                        .font(.system(size: 16))
                                        .foregroundColor(Theme.textTertiary)
                                )
                        }
                    }
                )
                .clipped()
                .overlay(alignment: .bottomLeading) {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.8)],
                        startPoint: .center,
                        endPoint: .bottom
                    )
                    Text(group.title)
                        .font(Theme.micro(8))
                        .foregroundColor(.white)
                        .lineLimit(2)
                        .padding(4)
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.cornerSmall, style: .continuous))
    
        }
    }
}

/// A shelf's header, in the bold title size Trop's Home uses above each shelf. Same text as the
/// section label it replaces; only the type changes.
struct ShelfTitle: View {
    let text: String

    var body: some View {
        WithPerceptionTracking {
            Text(text)
                .font(.system(size: 21, weight: .bold))
                .foregroundColor(Theme.textPrimary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 14)
                .padding(.bottom, 2)
                .accessibilityAddTraits(.isHeader)
    
        }
    }
}
