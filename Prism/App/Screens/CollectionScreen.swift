import SwiftUI
import UIKit

/// What a home card, a search row or a link opens: an album, a playlist, or a mood's shelf.
///
/// The top of the page is the record: its cover, blurred, dissolving into the album's own
/// colour, with a small sharp square of the same cover and the facts beside it — the name in
/// bold, the year and the number of songs, the artist's name under those. Below that, the
/// rows. They are names, not files: the engine resolves each as it reaches it, so pressing
/// play starts the first track immediately and leaves the rest to arrive on their own.
struct CollectionScreen: View {
    let title: String
    let browseID: String

    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var player: LocalPlayer
    @StateObject private var cache = StreamCache.shared

    @State private var tracks: [RemoteTrack] = []
    /// The page's own header, when YouTube Music sends one. Albums, playlists and mixes
    /// all answer with a cover, a title and two lines of metadata; the list is what the
    /// page used to be, and it is the least of it.
    @State private var header: CollectionHeader?
    @State private var hero: UIImage?
    @State private var accent: Color = Theme.accent
    @State private var collapse: CGFloat = 0
    @Environment(\.presentationMode) private var presentation
    @State private var isLoading = false
    @State private var error: String?

    /// The album's colour, or white when that colour is too dark to carry a dark glyph.
    private var keyTint: Color {
        PageAccent.isReadable(accent) ? accent : .white
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                StickyHero(image: hero, tint: accent, height: 300, space: "collection") {
                    facts
                }

                if !tracks.isEmpty {
                    controls
                        .padding(.horizontal, Theme.gutter)
                        .padding(.top, 12)
                }

                rows
                    .padding(.horizontal, Theme.gutter)
                    .padding(.top, 14)
            }
            .padding(.bottom, 20)
            .onHeroCollapse { collapse = $0 }
        }
        .coordinateSpace(name: "collection")
        .background(Theme.background.ignoresSafeArea())
        .overlay(alignment: .top) {
            StickyPageBar(title: header?.title ?? title, collapse: collapse) {
                presentation.wrappedValue.dismiss()
            }
        }
        .navigationBarHidden(true)
        .keepsSwipeBack()
        .onAppear(perform: load)
    }

    // MARK: - Header

    /// The small square cover and the three facts, sitting on the bottom of the blurred one.
    /// The order is the owner's: the name, then what the record is, then whose it is.
    private var facts: some View {
        HStack(alignment: .bottom, spacing: 12) {
            RemoteArtwork(url: header?.artworkURL, size: 88, radius: 8)

            VStack(alignment: .leading, spacing: 3) {
                Marquee(resetID: header?.title ?? title) {
                    Text(header?.title ?? title)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                }
                .frame(height: 25)

                let meta = header?.yearAndCount ?? ""
                if !meta.isEmpty {
                    Text(meta)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.62))
                        .lineLimit(1)
                }

                // The names on an album are the way to the artists, and each one is its own
                // way: a record credited to two people owed two links, not one that always
                // opened whoever came first.
                let artists = ArtistCredits.names(in: header?.artistName ?? "")
                if !artists.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(Array(artists.enumerated()), id: \.offset) { index, name in
                            if index > 0 {
                                Text(", ")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundColor(.white.opacity(0.7))
                            }
                            NavigationLink(
                                destination: LookupScreen(
                                    request: PageRequest(title: name, lookup: .artist(name))
                                )
                            ) {
                                Text(name)
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            RoundIconButton(
                systemImage: "play.fill",
                filled: true,
                tint: keyTint,
                accessibility: "Play"
            ) { play(from: 0) }
            RoundIconButton(systemImage: "shuffle", accessibility: "Shuffle") { mix() }
        }
    }

    // MARK: - Rows

    @ViewBuilder
    private var rows: some View {
        if isLoading, tracks.isEmpty {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.7)
                Text("Loading…")
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
        } else if let error, tracks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(error)
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try again") { load() }
                    .font(Theme.detail(12))
                    .foregroundColor(Theme.accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
        } else if tracks.isEmpty, !isLoading {
            Text("Nothing to show here.")
                .font(Theme.body(12))
                .foregroundColor(Theme.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                    Button {
                        play(from: index)
                    } label: {
                        HStack(spacing: 10) {
                            RemoteArtwork(url: track.artworkURL, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .font(Theme.body(13))
                                    .foregroundColor(Theme.textPrimary)
                                    .lineLimit(1)
                                Text(track.artist)
                                    .font(Theme.micro(10))
                                    .foregroundColor(Theme.textTertiary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            if track.duration > 0 {
                                Text(Fmt.time(track.duration))
                                    .font(Theme.mono(9))
                                    .foregroundColor(Theme.textTertiary)
                            }
                        }
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().background(Theme.edge).padding(.leading, 50)
                }
            }
        }
    }

    // MARK: - Data

    private func load() {
        guard !isLoading, tracks.isEmpty else { return }

        // Coming back to a page you already opened costs nothing.
        if let remembered = HomeFeed.shared.cachedCollection(browseID) {
            header = remembered.header
            tracks = remembered.tracks
            Trace.mark("collection.cached \(remembered.tracks.count)")
            Task { await loadHero(remembered.header?.artworkURL, key: browseID) }
            return
        }

        isLoading = true
        error = nil
        Task {
            do {
                let found = try await YTMusicHome.collection(browseID: browseID)
                header = found.header
                tracks = found.tracks
                HomeFeed.shared.remember(found, for: browseID)
                if found.tracks.isEmpty { error = "YouTube Music returned nothing for this." }
                await loadHero(found.header?.artworkURL, key: browseID)
            } catch {
                self.error = error.localizedDescription
            }
            isLoading = false
        }
    }

    /// The blurred cover and the page's colour, from one download. The blur is rendered once
    /// per cover by `BlurredArt`, which is the same cache the player's backdrop uses — a
    /// page that blurred its own cover on every redraw would be a page that stutters.
    private func loadHero(_ url: URL?, key: String) async {
        if let colour = await PageAccent.color(for: url) { accent = colour }
        guard let data = await PageArtwork.data(for: url) else { return }
        hero = PageArtwork.blurred(data, key: key, radius: 40)
    }

    private func play(from index: Int) {
        guard tracks.indices.contains(index) else { return }
        let all = tracks
        player.prepare(cache.placeholder(for: all[index]))
        app.showPlayer = true
        Task { await RemoteAutoplay.shared.play(all, startingAt: index, player: player) }
    }

    private func mix() {
        guard !tracks.isEmpty else { return }
        let all = tracks.shuffled()
        player.prepare(cache.placeholder(for: all[0]))
        app.showPlayer = true
        Task { await RemoteAutoplay.shared.play(all, startingAt: 0, player: player) }
    }
}
