import SwiftUI
import Perception

/// Hosts ``LyricsPanel`` on Prism's player: Prism's lyrics go in through the adapter, and Prism's
/// `LocalPlayer` drives the lyric clock.
///
/// The player keeps time silently (see `PlaybackClock`), so this view takes its position from the
/// clock's tick via `onReceive`, which leaves this view's own body alone. Between ticks the lyric
/// clock carries the last report forward on its display link.
struct BitChordLyricsHost: View {
    let document: LyricsDocument
    /// Identifies the song. A new key resets the clock so the last song's position is not taken for a seek.
    let trackKey: String
    let player: LocalPlayer
    let onSeek: (TimeInterval) -> Void

    @State private var clock = LyricFrameClock()
    @State private var lines: [BCLyricLine] = []
    @ObservedObject private var prefs = LyricsPrefs.shared
    @ObservedObject private var dev = DevOptions.shared

    /// Prism's lyric size over BitChord's plain size (see `lyricPointScale`).
    private var pointScale: CGFloat {
        prefs.size.points * CGFloat(dev.lyricScale) / LyricTypeface.plainSize
    }

    var body: some View {
        WithPerceptionTracking {
            LyricsPanel(
                lines: lines,
                trackKey: trackKey,
                clock: clock,
                isPlaying: player.isPlaying,
                onSeek: { ms in onSeek(TimeInterval(ms) / 1_000) }
            )
            .environment(\.lyricPointScale, pointScale)
            .onAppear {
                lines = BitChordLyricAdapter.lines(from: document.lines)
                clock.source = { [player] in
                    (positionMs: Int(player.currentTime * 1_000), isPlaying: player.isPlaying)
                }
                clock.reset(positionMs: Int(player.currentTime * 1_000), isPlaying: player.isPlaying)
            }
            .onChange(of: trackKey) { _ in
                clock.reset(positionMs: Int(player.currentTime * 1_000), isPlaying: player.isPlaying)
            }
            // Online lyrics can land after the track has started; the count is enough to notice.
            .onChange(of: document.lines.count) { _ in
                lines = BitChordLyricAdapter.lines(from: document.lines)
            }
            .onReceive(PlaybackClock.shared.$tick) { _ in
                clock.report(positionMs: Int(player.currentTime * 1_000), isPlaying: player.isPlaying)
            }
        }
    }
}
