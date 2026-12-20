import SwiftUI

/// An artist's page: who it is, and the songs that will play.
///
/// The header is the point — a big round picture, the name, the subscriber line — and
/// under it the top songs, because that is what a page is for: pressing one thing and
/// hearing something. The albums rail is not here yet on purpose. A page that ends after
/// its top songs is smaller than the real thing; a page that ends in an empty rail is a
/// promise it did not keep.
struct ArtistScreen: View {
    let browseID: String
    /// What the card that opened this said the artist was called. Shown until the page's
    /// own header arrives, so the title never reads as a blank bar.
    let title: String

    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var player: LocalPlayer
    @StateObject private var cache = StreamCache.shared
    @State private var page: RemoteArtist?
    @State private var isLoading = false
    @State private var error: String?

    private var name: String {
        if let page, !page.name.isEmpty { return page.name }
        return title
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                header

                if isLoading, page == nil {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.7)
                        Text("Loading…")
                            .font(Theme.body(12))
                            .foregroundColor(Theme.textTertiary)
                    }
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
                            .padding(.vertical, 8)
                    } else {
                        songs(page)
                    }
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 20)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { load() }
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 10) {
            // A circle, not a rounded square: an artist is a person, and that is the one
            // shape that says so without a caption.
            RemoteArtwork(url: page?.artworkURL, size: 132, radius: 66)
                .padding(.top, 8)

            Text(name)
                .font(Theme.display(22))
                .foregroundColor(Theme.textPrimary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)

            if let subtitle = page?.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textSecondary)
                    .lineLimit(1)
            }

            if let page, !page.topSongs.isEmpty {
                PillButton(title: "Play", systemImage: "play.fill", prominent: true) {
                    play(from: 0)
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Songs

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
            return
        }

        isLoading = true
        error = nil
        Task {
            do {
                let found = try await YTArtist.page(browseID: browseID)
                page = found
                HomeFeed.shared.remember(found, for: browseID)
            } catch {
                self.error = error.localizedDescription
            }
            isLoading = false
        }
    }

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
}
