import SwiftUI

/// Home: the two big actions, the listening numbers, and the shelves — the
/// Crest home shape, fitted to 320×568.
struct HomeScreen: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LocalLibrary
    @EnvironmentObject private var player: LocalPlayer
    @EnvironmentObject private var network: NetworkStatus
    @StateObject private var feed = HomeFeed()

    private var pinned: TrackGroup? {
        guard let key = app.pinnedAlbumKey else { return nil }
        return library.albums.first { $0.id == key }
    }

    private var recent: [Track] {
        app.recentlyPlayed(in: library.tracks)
    }

    var body: some View {
        NavigationView {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Home")
                        .font(Theme.display(30))
                        .foregroundColor(Theme.textPrimary)
                        .padding(.top, 4)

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
                                // Crest's segmented level bar, as listening share
                                // of a 10-hour reference.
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

                    if library.isScanning {
                        HStack(spacing: 8) {
                            ProgressView()
                                .scaleEffect(0.7)
                            Text("Scanning…")
                                .font(Theme.body(13))
                                .foregroundColor(Theme.textSecondary)
                        }
                    }

                    if library.tracks.isEmpty && !library.isScanning {
                        EmptyNote(
                            icon: "folder.badge.plus",
                            title: "No music yet",
                            message: "Copy audio into the app's folder in the Files app, then pull to rescan from Settings."
                        )
                    }

                    if network.isOnline {
                        onlineHalf
                    }

                    if let pinned {
                        SectionLabel(text: "Pinned")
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
                                        .tracking(0.8)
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
                        SectionLabel(text: "Recently played")
                        recentShelf(recent)
                    }

                    if !library.albums.isEmpty {
                        SectionLabel(text: "Albums")
                        albumShelf
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 12)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationBarHidden(true)
        }
        .navigationViewStyle(.stack)
        // Without this the feed is never asked for, and Home shows only its
        // local shelves — which is exactly what "no cards" looked like.
        .onAppear {
            if network.isOnline { feed.loadIfNeeded() }
        }
        .onChange(of: network.isOnline) { online in
            if online { feed.loadIfNeeded() }
        }
    }

    // MARK: - The online half (YouTube Music's feed)

    /// BitChord's home shape: chips across the top, then the feed's own shelves,
    /// with the local library kept underneath rather than replaced.
    @ViewBuilder
    private var onlineHalf: some View {
        if !feed.chips.isEmpty {
            chipsRow
        }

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

        ForEach(feed.shelves) { shelf in
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: shelf.title)
                shelfRow(shelf)
            }
        }
    }

    private var chipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(feed.chips) { chip in
                    NavigationLink(destination: CollectionScreen(title: chip.title, browseID: chip.browseID ?? "")) {
                        Text(chip.title.uppercased())
                            .font(Theme.micro(10))
                            .tracking(1.0)
                            .foregroundColor(Theme.textSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(Theme.panel)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func shelfRow(_ shelf: HomeShelf) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(shelf.items) { item in
                    if let browseID = item.browseID, item.videoID == nil {
                        NavigationLink(destination: CollectionScreen(title: item.title, browseID: browseID)) {
                            card(item)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            play(item)
                        } label: {
                            card(item)
                        }
                        .buttonStyle(.plain)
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
                }
            }
            .padding(.vertical, 2)
        }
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

/// An album or artist page: big art, the actions, and the tracks with their
/// real format readout.
struct AlbumDetailScreen: View {
    let group: TrackGroup
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var player: LocalPlayer
    @EnvironmentObject private var downloads: DownloadStore

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                ArtworkView(image: group.artwork, size: 180, radius: 14)
                    .padding(.top, 8)
                VStack(spacing: 4) {
                    Text(group.title)
                        .font(Theme.display(22))
                        .foregroundColor(Theme.textPrimary)
                        .multilineTextAlignment(.center)
                    Text(group.subtitle)
                        .font(Theme.body(14))
                        .foregroundColor(Theme.textSecondary)
                }

                HStack(spacing: 10) {
                    PillButton(title: "Play", systemImage: "play.fill", prominent: true) {
                        player.playAll(group.tracks)
                    }
                    PillButton(title: "Shuffle", systemImage: "shuffle") {
                        player.playAll(group.tracks, shuffled: true)
                    }
                }

                // Keeping an album is the only way an offline app has anything to
                // play, so the control lives here rather than in a settings page.
                downloadRow

                VStack(spacing: 0) {
                    ForEach(group.tracks) { track in
                        Button(action: {
                            player.play(track, in: group.tracks)
                        }) {
                            TrackRow(track: track, isCurrent: player.current?.id == track.id)
                        }
                        .buttonStyle(.plain)
                        Divider().background(Theme.edge).padding(.leading, 58)
                    }
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 20)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(group.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button(app.pinnedAlbumKey == group.id ? "Unpin" : "Pin") {
                app.pinnedAlbumKey = app.pinnedAlbumKey == group.id ? nil : group.id
            }
            .font(Theme.detail(13))
            .foregroundColor(Theme.accent)
        }
    }

    /// Keeping an album is the only way an offline app has anything to play, so
    /// the control lives on the album rather than in a settings page.
    @ViewBuilder
    private var downloadRow: some View {
        let kept = downloads.downloadedCount(in: group)
        let all = group.tracks.count
        if downloads.isBusy, kept < all {
            HStack(spacing: 6) {
                ProgressView().scaleEffect(0.6)
                Text("Keeping \(downloads.done) of \(downloads.total)")
                    .font(Theme.micro(10))
                    .foregroundColor(Theme.textTertiary)
            }
        } else if kept >= all, all > 0 {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 11))
                Text("Downloaded")
                    .font(Theme.micro(10))
                    .tracking(0.8)
            }
            .foregroundColor(Theme.accent)
        } else if downloads.isBusy {
            HStack(spacing: 6) {
                ProgressView().scaleEffect(0.6)
                Text("Keeping \(downloads.done) of \(downloads.total)")
                    .font(Theme.micro(10))
                    .foregroundColor(Theme.textTertiary)
            }
        } else {
            Button {
                downloads.download(group.tracks)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 11))
                    Text(kept == 0 ? "Download" : "Download the rest")
                        .font(Theme.micro(10))
                        .tracking(0.8)
                }
                .foregroundColor(Theme.textSecondary)
            }
            .buttonStyle(.plain)
        }
    }
}
