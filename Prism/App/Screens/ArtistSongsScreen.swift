import SwiftUI
import Perception

/// Every top song the artist page found, in a list.
///
/// The page shows five rows of four because that is what a page can hold; "See all" is the rest
/// of the same answer, not another request — the shelf arrives whole and the grid was only ever
/// showing the first twenty of it.
struct ArtistSongsScreen: View {
    let name: String
    let songs: [RemoteTrack]

    @EnvironmentObject private var app: AppState
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @StateObject private var cache = StreamCache.shared

    var body: some View {
        WithPerceptionTracking {
            ScrollView(showsIndicators: false) {
                ListStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name)
                                .font(Theme.display(22))
                                .foregroundColor(Theme.textPrimary)
                                .lineLimit(1)
                            Text(Fmt.count(songs.count, "song"))
                                .font(Theme.micro(9))
                                .letterSpacing(0.8)
                                .foregroundColor(Theme.textTertiary)
                        }
                        Spacer(minLength: 0)
                        RoundIconButton(
                            systemImage: "play.fill",
                            filled: true,
                            tint: Theme.accent,
                            accessibility: "Play all"
                        ) { play(from: 0) }
                        RoundIconButton(systemImage: "shuffle", accessibility: "Shuffle") { mix() }
                    }
                    .padding(.bottom, 14)

                    ForEach(Array(songs.enumerated()), id: \.element.id) { index, track in
                        Button {
                            play(from: index)
                        } label: {
                            RemoteTrackRow(track: track, isBusy: cache.isBusy(track.id))
                        }
                        .buttonStyle(.plain)
                        .disabled(cache.isBusy(track.id))
                        .opacity(cache.isBusy(track.id) ? 0.6 : 1)
                        .remoteSongMenu(track)
                        Divider().background(Theme.edge).padding(.leading, 56)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.top, 8)
            }
            .bottomContentInset()
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
    
        }
    }

    private func play(from index: Int) {
        guard songs.indices.contains(index) else { return }
        let all = named(songs)
        player.prepare(cache.placeholder(for: all[index]))
        app.showPlayer = true
        Task { await RemoteAutoplay.shared.play(all, startingAt: index, player: player) }
    }

    /// The songs with the artist's name where a row left it out, so none plays as "Unknown Artist".
    private func named(_ songs: [RemoteTrack]) -> [RemoteTrack] {
        songs.map { $0.filling(artist: name, album: nil) }
    }

    private func mix() {
        guard !songs.isEmpty else { return }
        let all = named(songs).shuffled()
        player.prepare(cache.placeholder(for: all[0]))
        app.showPlayer = true
        Task { await RemoteAutoplay.shared.play(all, startingAt: 0, player: player) }
    }
}
