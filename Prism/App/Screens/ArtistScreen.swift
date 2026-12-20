import SwiftUI
import UIKit

/// An artist's page: the photograph first, then the two keys and the songs.
///
/// The picture is the page. It fills the top of the screen and dissolves into black, the
/// name sits in the dissolving part, and everything you can press is one row underneath:
/// subscribe on the left, play and mix on the right. The top songs follow, because that is
/// what a page is for — pressing one thing and hearing something.
struct ArtistScreen: View {
    let browseID: String
    /// What the card that opened this said the artist was called. Shown until the page's
    /// own header arrives, so the title never reads as a blank bar.
    let title: String

    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var player: LocalPlayer
    @StateObject private var cache = StreamCache.shared

    @State private var page: RemoteArtist?
    @State private var hero: UIImage?
    @State private var accent: Color = Theme.accent
    @State private var isLoading = false
    @State private var error: String?

    @State private var collapse: CGFloat = 0
    @Environment(\.presentationMode) private var presentation
    @State private var subscribed = false
    @State private var subscribing = false
    @State private var subscribeNote: String?

    private var name: String {
        if let page, !page.name.isEmpty { return page.name }
        return title
    }

    /// The accent the page paints with — the photograph's own colour, or the app's when the
    /// photograph has none. Dark accents are not used for a filled key: a glyph the colour
    /// of the app's background needs a circle bright enough to carry it.
    private var keyTint: Color {
        PageAccent.isReadable(accent) ? accent : .white
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                StickyHero(image: hero, tint: Theme.background, height: 340, space: "artist") {
                    VStack(alignment: .leading, spacing: 4) {
                        // A long artist name moves rather than being cut in half — the same
                        // rule as the player's title.
                        Marquee(resetID: name) {
                            Text(name)
                                .font(.system(size: 30, weight: .bold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                        }
                        .frame(height: 39)
                        if let subtitle = page?.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(Theme.body(12))
                                .foregroundColor(.white.opacity(0.65))
                                .lineLimit(1)
                        }
                    }
                }

                controls
                    .padding(.horizontal, Theme.gutter)
                    .padding(.top, 12)

                if let subscribeNote {
                    Text(subscribeNote)
                        .font(Theme.detail(11))
                        .foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Theme.gutter)
                        .padding(.top, 8)
                }

                content
                    .padding(.horizontal, Theme.gutter)
                    .padding(.top, 14)
            }
            .padding(.bottom, 20)
            .onHeroCollapse { collapse = $0 }
        }
        .coordinateSpace(name: "artist")
        .background(Theme.background.ignoresSafeArea())
        // The photograph is the header until it is gone, and then the bar is.
        .overlay(alignment: .top) {
            StickyPageBar(title: name, collapse: collapse) {
                presentation.wrappedValue.dismiss()
            }
        }
        .navigationBarHidden(true)
        .keepsSwipeBack()
        .onAppear {
            subscribed = SubscribedChannels.contains(browseID)
            load()
        }
    }

    // MARK: - Keys

    private var controls: some View {
        HStack(spacing: 10) {
            SubscribeButton(subscribed: subscribed, isBusy: subscribing) {
                toggleSubscribe()
            }
            Spacer(minLength: 0)
            RoundIconButton(
                systemImage: "play.fill",
                filled: true,
                tint: keyTint,
                accessibility: "Play"
            ) { play(from: 0) }
            RoundIconButton(systemImage: "shuffle", accessibility: "Mix") { mix() }
        }
    }

    // MARK: - Songs

    @ViewBuilder
    private var content: some View {
        if isLoading, page == nil {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.7)
                Text("Loading…")
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
        } else if let error, page == nil {
            VStack(alignment: .leading, spacing: 8) {
                Text(error)
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try again") {
                    self.error = nil
                    load(force: true)
                }
                .font(Theme.detail(12))
                .foregroundColor(Theme.accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
        } else if let page {
            if page.topSongs.isEmpty {
                Text("Nothing to play here yet.")
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            } else {
                songs(page)
            }
        }
    }

    private func songs(_ page: RemoteArtist) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(text: "Top songs")
            ForEach(Array(page.topSongs.enumerated()), id: \.element.id) { index, track in
                Button {
                    play(from: index)
                } label: {
                    RemoteTrackRow(track: track, isBusy: cache.isBusy(track.id))
                }
                .buttonStyle(.plain)
                .disabled(cache.isBusy(track.id))
                .opacity(cache.isBusy(track.id) ? 0.6 : 1)
                Divider().background(Theme.edge).padding(.leading, 56)
            }
        }
    }

    // MARK: - Data

    private func load(force: Bool = false) {
        guard !isLoading, force || page == nil else { return }

        // A page you already opened costs nothing — the same rule the collection pages
        // have had since the day they were added twice.
        if !force, let remembered = HomeFeed.shared.cachedArtist(browseID) {
            page = remembered
            Trace.mark("artist.cached \(remembered.topSongs.count)")
            Task { await loadHero(remembered.artworkURL) }
            return
        }

        isLoading = true
        error = nil
        Task {
            do {
                let found = try await YTArtist.page(browseID: browseID)
                page = found
                HomeFeed.shared.remember(found, for: browseID)
                await loadHero(found.artworkURL)
            } catch {
                self.error = error.localizedDescription
            }
            isLoading = false
        }
    }

    /// The photograph and the colour it gives the page. One download, and the accent is
    /// computed from the same bytes: the page and the player should agree about a record.
    private func loadHero(_ url: URL?) async {
        if let colour = await PageAccent.color(for: url) { accent = colour }
        guard let data = await PageArtwork.data(for: url) else { return }
        hero = PageArtwork.image(data)
    }

    // MARK: - Acts

    /// The player opens on the tap, not on the first sound: resolving a catalogue track is
    /// a match, a stream URL and a download, and a row that sits still for that long reads
    /// as broken.
    private func play(from index: Int) {
        guard let page, page.topSongs.indices.contains(index) else { return }
        let all = page.topSongs
        player.prepare(cache.placeholder(for: all[index]))
        app.showPlayer = true
        Task { await RemoteAutoplay.shared.play(all, startingAt: index, player: player) }
    }

    /// The same songs, in an order nobody chose. "Mix" is what the button in the reference
    /// app is called; what it does here is shuffle, and it does not pretend to be a radio.
    private func mix() {
        guard let page, !page.topSongs.isEmpty else { return }
        let all = page.topSongs.shuffled()
        player.prepare(cache.placeholder(for: all[0]))
        app.showPlayer = true
        Task { await RemoteAutoplay.shared.play(all, startingAt: 0, player: player) }
    }

    private func toggleSubscribe() {
        guard !subscribing else { return }
        let wanted = !subscribed
        subscribing = true
        subscribeNote = nil
        Task {
            let failure = await Subscriptions.set(wanted, channelID: browseID)
            if let failure {
                // Google's own sentence, in the place the button is.
                subscribeNote = failure
            } else {
                subscribed = wanted
                SubscribedChannels.remember(browseID, subscribed: wanted)
            }
            subscribing = false
        }
    }
}
