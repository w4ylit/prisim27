import SwiftUI

/// The Apple Music player: the visual core of BitChord's player (its `PortraitPlayer`), ported to
/// run on Prism's `LocalPlayer` and sized for the iPhone SE. What is here: a blurred backdrop, the
/// cover that shrinks when the music pauses, the current lyric line, the scrubber and transport.
/// What is not here, because it depends on BitChord's own engine and modules: the canvas
/// animation, the mesh backdrop, listen-together, and lyric sharing.
///
/// Licensed GPL-3.0, as BitChord-iOS is.
struct AppleMusicPlayerView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var player: LocalPlayer
    @Environment(\.playerInk) private var ink
    @ObservedObject private var clock = PlaybackClock.shared

    /// The fraction the finger is at while scrubbing. Nil when the clock drives the bar.
    @State private var scrubFraction: Double?
    /// The blurred cover behind the page, made once per song.
    @State private var backdrop: UIImage?

    var body: some View {
        ZStack {
            background
            GeometryReader { geo in
                let insets = ScreenMetrics.safeAreaInsets
                let usable = max(0, geo.size.height - insets.top - insets.bottom)
                // Sized from what is left, as the classic player does, so an SE keeps the controls on screen.
                let side = max(120, min(geo.size.width - 64, usable * 0.36))

                VStack(spacing: 0) {
                    topBar
                        .padding(.top, insets.top + 4)

                    Spacer(minLength: 8)

                    cover(side: side)

                    Spacer(minLength: 14)

                    titleBlock
                    lyricLine
                        .padding(.top, 10)

                    Spacer(minLength: 12)

                    scrubber
                    transport
                        .padding(.top, 10)

                    Spacer(minLength: 8)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, insets.bottom + 12)
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .foregroundColor(ink.primary)
        .task(id: player.current?.id) {
            await loadBackdrop()
        }
    }

    // MARK: - Background

    private var background: some View {
        ZStack {
            Color.black
            if app.playerBackdropBlur, let backdrop {
                Image(uiImage: backdrop)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            }
            // A veil so the text reads on any cover.
            Color.black.opacity(0.32)
        }
        .ignoresSafeArea()
        .animation(Motion.standard, value: backdrop != nil)
    }

    private func loadBackdrop() async {
        guard let track = player.current, let data = track.artworkData else {
            backdrop = nil
            return
        }
        let key = StreamCache.artworkKey(track.id)
        // Off the main thread: the blur is the expensive part of this page.
        let image = await Task.detached(priority: .userInitiated) {
            PageArtwork.blurred(data, key: key, radius: 40)
        }.value
        backdrop = image
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack {
            Button {
                app.showPlayer = false
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Close player")

            Spacer()

            Text("Now Playing")
                .font(Theme.micro(11))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundColor(ink.secondary)

            Spacer()

            // Balances the close button, so the label stays centred.
            Color.clear.frame(width: 44, height: 36)
        }
    }

    // MARK: - Cover

    private func cover(side: CGFloat) -> some View {
        // Shrinks while paused, as Apple Music's does, and grows back when playing.
        let scale: CGFloat = player.isPlaying ? 1 : 0.86
        return Group {
            if let art = player.current?.artwork {
                Image(uiImage: art)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Theme.panel
                    Image(systemName: "music.note")
                        .font(.system(size: side * 0.3, weight: .light))
                        .foregroundColor(ink.tertiary)
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: Color.black.opacity(0.35), radius: 18, y: 8)
        .scaleEffect(scale)
        .animation(Motion.gentle, value: player.isPlaying)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Title

    private var titleBlock: some View {
        VStack(spacing: 4) {
            Text(player.current?.title ?? "Nothing playing")
                .font(Theme.title(20))
                .foregroundColor(ink.primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
            Text(artistLine)
                .font(Theme.body(15))
                .foregroundColor(ink.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
        }
    }

    private var artistLine: String {
        guard let track = player.current else { return "" }
        return track.artist.isEmpty ? track.album : track.artist
    }

    // MARK: - Lyrics

    /// One line at a time, the line being sung. Untimed lyrics show nothing here, by the same rule as
    /// the rest of the app.
    @ViewBuilder
    private var lyricLine: some View {
        if let index = player.focusLineIndex, let lines = player.lyrics?.lines, lines.indices.contains(index) {
            Text(lines[index].text)
                .font(Theme.body(15))
                .foregroundColor(ink.primary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 36)
                .id(index)
                .transition(.opacity)
                .animation(Motion.quick, value: index)
        } else {
            Color.clear.frame(height: 36)
        }
    }

    // MARK: - Scrubber

    private var duration: TimeInterval { player.duration }

    private var progress: Double {
        if let scrubFraction { return scrubFraction }
        guard duration > 0 else { return 0 }
        return min(1, max(0, player.currentTime / duration))
    }

    private var scrubber: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(ink.primary.opacity(0.28))
                        .frame(height: 4)
                    Capsule()
                        .fill(ink.primary)
                        .frame(width: max(0, width * progress), height: 4)
                }
                .frame(height: 24)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard width > 0 else { return }
                            scrubFraction = min(1, max(0, Double(value.location.x / width)))
                        }
                        .onEnded { value in
                            guard width > 0 else { scrubFraction = nil; return }
                            let fraction = min(1, max(0, Double(value.location.x / width)))
                            if duration > 0 {
                                player.seek(to: fraction * duration)
                            }
                            scrubFraction = nil
                        }
                )
            }
            .frame(height: 24)

            HStack {
                Text(Fmt.time(player.currentTime))
                Spacer()
                Text("-" + Fmt.time(max(0, duration - player.currentTime)))
            }
            .font(Theme.mono(11))
            .foregroundColor(ink.tertiary)
        }
    }

    // MARK: - Transport

    private var transport: some View {
        HStack {
            modeButton(symbol: "shuffle", active: player.shuffle) {
                player.shuffle.toggle()
            }
            Spacer()
            controlButton(symbol: "backward.fill", size: 26) { player.previous() }
            Spacer()
            playButton
            Spacer()
            controlButton(symbol: "forward.fill", size: 26) { player.next() }
            Spacer()
            modeButton(symbol: player.repeatMode.symbol, active: player.repeatMode != .off) {
                switch player.repeatMode {
                case .off: player.repeatMode = .all
                case .all: player.repeatMode = .one
                case .one: player.repeatMode = .off
                }
            }
        }
    }

    private var playButton: some View {
        Button {
            player.togglePlayPause()
        } label: {
            ZStack {
                if player.isPreparing {
                    ProgressView()
                        .tint(ink.primary)
                } else {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 34, weight: .semibold))
                        // Nudged right so the triangle looks centred, as in BitChord.
                        .offset(x: player.isPlaying ? 0 : 2)
                }
            }
            .frame(width: 64, height: 64)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
    }

    private func controlButton(symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 52, height: 52)
                .contentShape(Rectangle())
        }
    }

    private func modeButton(symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(active ? ink.primary : ink.tertiary)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
    }
}
