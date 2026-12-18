import SwiftUI

/// Apple Music iOS 27-shaped now-playing bar floating above the tab bar,
/// with the duration line along its bottom edge (template's mini bar,
/// salvaged unchanged).
struct MiniBar: View {
    @EnvironmentObject private var engine: MusicEngine
    @EnvironmentObject private var shell: ShellState
    @AppStorage(AppearanceSettings.appThemeKey)
    private var appThemeRaw = AppThemeMode.dark.rawValue
    @AppStorage(AppearanceSettings.amoledKey)
    private var amoled = false

    private var theme: AppTheme { .current(appThemeRaw, amoled: amoled) }

    var body: some View {
        if let track = engine.currentTrack {
            VStack(spacing: 0) {
                HStack(spacing: 11) {
                    ArtView(track: track, size: 40, radius: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        MarqueeText(
                            text: track.title,
                            font: .system(size: 14, weight: .semibold),
                            color: theme.primaryText,
                            height: 18
                        )
                        MarqueeText(
                            text: track.artist,
                            font: .system(size: 12),
                            color: theme.secondaryText,
                            height: 16
                        )
                    }
                    Spacer(minLength: 8)
                    Button(action: { engine.togglePlayPause() }) {
                        Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(theme.primaryText)
                            .frame(width: 34, height: 34)
                    }
                    .accessibilityLabel(engine.isPlaying ? "Pause" : "Play")
                    Button(action: { engine.nextTrack() }) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(theme.primaryText)
                            .frame(width: 30, height: 34)
                    }
                    .accessibilityLabel("Next track")
                }
                .buttonStyle(PressableIconButtonStyle())
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                // Duration bar: playback progress along the bottom edge
                // of the now-playing bar.
                miniProgressLine(track: track)
            }
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
            .contentShape(Rectangle())
            .onTapGesture { shell.showPlayer = true }
        }
    }

    /// Thin duration bar pinned to the bottom edge of the now-playing bar:
    /// accent-colored fill = elapsed fraction of the current track.
    private func miniProgressLine(track: TrackItem) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Color.white.opacity(0.16)
                theme.accent
                    .frame(width: geo.size.width * miniProgress(track))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }

    private func miniProgress(_ track: TrackItem) -> CGFloat {
        guard track.duration > 0 else { return 0 }
        return CGFloat(min(max(engine.currentTime / track.duration, 0), 1))
    }
}
