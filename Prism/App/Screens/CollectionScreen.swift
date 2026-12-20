import SwiftUI

/// What a home card or a chip opens: an album, a playlist, or a mood's shelf,
/// listed as tracks and playable as one queue.
///
/// The rows are names, not files — the engine resolves each as it reaches it, so
/// pressing play here starts the first track immediately and leaves the rest to
/// arrive on their own.
struct CollectionScreen: View {
    let title: String
    let browseID: String

    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var player: LocalPlayer
    @State private var tracks: [RemoteTrack] = []
    /// The page's own header, when YouTube Music sends one. Albums, playlists and mixes
    /// all answer with a cover, a title and two lines of metadata; the list is what the
    /// page used to be, and it is the least of it.
    @State private var header: CollectionHeader?
    @State private var isLoading = false
    @State private var error: String?

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                if let header {
                    headerBlock(header)
                } else {
                    Text(title)
                        .font(Theme.display(24))
                        .foregroundColor(Theme.textPrimary)
                        .padding(.top, 4)
                }

                if isLoading, tracks.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.7)
                        Text("Loading…")
                            .font(Theme.body(12))
                            .foregroundColor(Theme.textTertiary)
                    }
                    .padding(.vertical, 8)
                } else if let error, tracks.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(error)
                            .font(Theme.body(12))
                            .foregroundColor(Theme.textSecondary)
                        Button("Try again") { load() }
                            .font(Theme.detail(12))
                            .foregroundColor(Theme.accent)
                    }
                    .padding(.vertical, 8)
                } else if tracks.isEmpty, !isLoading {
                    Text("Nothing to show here.")
                        .font(Theme.body(12))
                        .foregroundColor(Theme.textTertiary)
                        .padding(.vertical, 8)
                } else {
                    if !tracks.isEmpty {
                        PillButton(title: "Play", systemImage: "play.fill", prominent: true) {
                            play(from: 0)
                        }
                        .padding(.bottom, 2)
                    }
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
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 12)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
    }

    /// Cover, name, and the two metadata lines. Centred, because a collection is one
    /// thing — the same shape an album page has had since long before this app existed.
    private func headerBlock(_ header: CollectionHeader) -> some View {
        VStack(spacing: 9) {
            RemoteArtwork(url: header.artworkURL, size: 160, radius: 10)
                .padding(.top, 8)
            Text(header.title)
                .font(Theme.display(20))
                .foregroundColor(Theme.textPrimary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            if !header.subtitle.isEmpty {
                Text(header.subtitle)
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
            }
            if !header.detail.isEmpty {
                Text(header.detail)
                    .font(Theme.micro(10))
                    .foregroundColor(Theme.textTertiary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func load() {
        guard !isLoading, tracks.isEmpty else { return }

        // Coming back to a page you already opened costs nothing.
        if let remembered = HomeFeed.shared.cachedCollection(browseID) {
            header = remembered.header
            tracks = remembered.tracks
            Trace.mark("collection.cached \(remembered.tracks.count)")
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
            } catch {
                self.error = error.localizedDescription
            }
            isLoading = false
        }
    }

    private func play(from index: Int) {
        guard tracks.indices.contains(index) else { return }
        let all = tracks
        player.prepare(StreamCache.shared.placeholder(for: all[index]))
        app.showPlayer = true
        Task { await RemoteAutoplay.shared.play(all, startingAt: index, player: player) }
    }
}
