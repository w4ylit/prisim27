import SwiftUI

/// Full-screen lyrics: the whole point of line-timed lyrics is that they fill
/// the display. Pushed from the player, never a strip under the artwork.
struct LyricsScreen: View {
    @EnvironmentObject private var player: LocalPlayer

    var body: some View {
        ZStack {
            background
            VStack(alignment: .leading, spacing: 0) {
                if let track = player.current {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(Theme.title(14))
                            .foregroundColor(Theme.textPrimary)
                            .lineLimit(1)
                        Text(track.artistKey)
                            .font(Theme.body(12))
                            .foregroundColor(Theme.textSecondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
                }

                if let document = player.lyrics, !document.lines.isEmpty {
                    LyricsPanelView(
                        document: document,
                        focusIndex: player.focusLineIndex,
                        onSeek: { time in player.seek(to: time) }
                    )
                    .padding(.horizontal, 20)
                } else {
                    emptyState
                }
            }
            .padding(.bottom, 12)
        }
        .navigationTitle("Lyrics")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var background: some View {
        let colors = player.palette.count >= 2 ? player.palette : LocalPlayer.fallbackPalette
        return LinearGradient(
            colors: [colors[0].opacity(0.55), colors[1].opacity(0.75), Theme.background],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "quote.bubble")
                .font(.system(size: 26))
                .foregroundColor(Theme.textTertiary)
            Text("No lyrics for this track")
                .font(Theme.title(15))
                .foregroundColor(Theme.textSecondary)
            Text("Embedded lyrics, or a .lrc file beside the audio, are picked up automatically.")
                .font(Theme.body(12))
                .foregroundColor(Theme.textTertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 32)
    }
}
