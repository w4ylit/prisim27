import SwiftUI
import Perception

/// The Apple Music player: the visual core of BitChord's player (its `PortraitPlayer`), ported to
/// run on Prism's `LocalPlayer` and laid out for the iPhone SE. What is here: a blurred backdrop,
/// the cover (which shrinks when the music pauses), the current lyric line, the scrubber, and the
/// transport. The lyric line opens the lyrics panel and the top-right key opens the queue; both use the
/// same panels as the other players (see `AppleMusicPages.swift`). What is not here, because it depends
/// on BitChord's own engine and modules: the canvas animation, the mesh backdrop, listen-together, and
/// lyric sharing.
///
/// Licensed GPL-3.0, as BitChord-iOS is.
/// The pages the Apple Music player opens over itself.
private enum AppleMusicPage {
    case lyrics, queue
}

struct AppleMusicPlayerView: View {
    @EnvironmentObject private var app: AppState
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @Environment(\.playerInk) private var ink
    @ObservedObject private var clock = PlaybackClock.shared

    /// The fraction the finger is at while scrubbing. Nil when the clock drives the bar.
    @State private var scrubFraction: Double?
    /// The blurred cover behind the page, made once per song.
    @State private var backdrop: UIImage?
    /// How bright the blurred cover is, from 0 to 1. Decides how much black goes over it.
    @State private var backdropLuminance: CGFloat = 0
    /// The lyrics or queue page open over the player, or nil for the player alone.
    @State private var page: AppleMusicPage?

    /// Side margin. BitChord uses 30 on phones; 28 keeps the cover big on a 320pt SE.
    private static let gutter: CGFloat = 28
    /// The smallest touch target, as in BitChord (44pt).
    private static let touch: CGFloat = 44

    var body: some View {
        WithPerceptionTracking {
            ZStack {
                background
                GeometryReader { geo in
                    let insets = ScreenMetrics.safeAreaInsets
                    // What is left under the status bar. The fixed-height rows take about 337pt on an SE
                    // (top bar with the inset, title, lyric slot, scrubber, transport, spacer minimums),
                    // which leaves about 230pt for the cover at 42% of 548pt. Full screen's cover is 241pt.
                    let usable = max(0, geo.size.height - insets.top - insets.bottom)
                    let side = max(160, min(geo.size.width - Self.gutter * 2, usable * 0.42))

                    VStack(spacing: 0) {
                        topBar
                            .padding(.top, insets.top)

                        Spacer(minLength: 8)

                        cover(side: side)

                        Spacer(minLength: 18)

                        titleBlock

                        lyricLine
                            .padding(.top, 8)

                        Spacer(minLength: 10)

                        scrubber

                        transport
                            .padding(.top, 6)
                            .padding(.bottom, max(insets.bottom, 12) + 4)
                    }
                    .padding(.horizontal, Self.gutter)
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                if let page {
                    pageSheet(page)
                }
            }
            .foregroundColor(ink.primary)
            .task(id: backdropID) {
                await loadBackdrop()
            }
    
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
            // A black tint over the blur, so the text reads. A dark cover already has its black, so it gets none.
            if app.playerBackdropBlur, backdrop != nil {
                Color.black.opacity(Self.veil(forLuminance: backdropLuminance))
            }
            // Darker toward the controls, so the transport and the lyric always read.
            LinearGradient(
                colors: [Color.black.opacity(0.28), Color.black.opacity(0.58)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .animation(Motion.standard, value: backdrop != nil)
    }

    /// The black tint's strength for a blurred cover of the given brightness: none for a dark cover, the most
    /// for a bright one, so the text stays readable on either.
    static func veil(forLuminance luminance: CGFloat) -> Double {
        let ramp = min(max((Double(luminance) - 0.2) / 0.3, 0), 1)
        return 0.55 * ramp
    }

    /// Changes when the song changes, and again when its cover arrives (a streamed song's cover comes after it starts).
    private var backdropID: String {
        guard let track = player.current else { return "" }
        let hasCover = ArtworkCache.shared.object(forKey: track.id as NSString) != nil || track.artworkData != nil
        return track.id + (hasCover ? "+" : "-")
    }

    private func loadBackdrop() async {
        guard let track = player.current else {
            backdrop = nil
            backdropLuminance = 0
            return
        }
        // The same blur as full screen. A streamed song's cover is in the cache, not on the track.
        let radius = CGFloat(DevOptions.shared.backdropBlur)
        let blurred = await Task.detached(priority: .userInitiated) { () -> (UIImage?, CGFloat) in
            let image = BlurredArt.image(forTrack: track, radius: radius)
            return (image, image.map(BlurredArt.luminance) ?? 0)
        }.value
        backdrop = blurred.0
        backdropLuminance = blurred.1
        Trace.mark("apple backdrop luminance \(Int(blurred.1 * 100))%, veil \(Int(Self.veil(forLuminance: blurred.1) * 100))%")
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack {
            Button {
                app.showPlayer = false
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: Self.touch, height: Self.touch)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Close player")

            Spacer()

            Text("Now Playing")
                .letterSpacing(0.6)
                .font(Theme.micro(11))
                .textCase(.uppercase)
                .foregroundColor(ink.secondary)

            Spacer()

            Button {
                withAnimation(Motion.quick) { page = .queue }
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: Self.touch, height: Self.touch)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Queue")
        }
        .frame(height: Self.touch)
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
                        .font(.system(size: side * 0.28, weight: .light))
                        .foregroundColor(ink.tertiary)
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: Color.black.opacity(0.4), radius: 20, y: 10)
        .scaleEffect(scale)
        .animation(Motion.gentle, value: player.isPlaying)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Title

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(player.current?.title ?? "Nothing playing")
                .font(Theme.title(20))
                .foregroundColor(ink.primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(artistLine)
                .font(Theme.body(15))
                .foregroundColor(ink.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var artistLine: String {
        guard let track = player.current else { return "" }
        return track.artist.isEmpty ? track.album : track.artist
    }

    // MARK: - Lyrics

    /// One line at a time, the line being sung, in a fixed-height slot so the controls never move.
    /// Untimed lyrics show nothing here, as in the rest of the app.
    @ViewBuilder
    private var lyricLine: some View {
        let index = player.focusLineIndex
        let lines = player.lyrics?.lines ?? []
        ZStack {
            if let index, lines.indices.contains(index) {
                // The ad-libs of this line sit under it, in the same block, as a small semibold line.
                VStack(spacing: 2) {
                    ZStack {
                        Text(lines[index].text)
                            .font(Theme.body(16))
                            .foregroundColor(lines[index].words.isEmpty ? ink.primary : ink.secondary)
                            .multilineTextAlignment(.center)
                            // As many lines as the line needs: a long line wraps, and is never cut short.
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity)
                        // Word-timed lines are swept word by word, as in the other styles.
                        if !lines[index].words.isEmpty {
                            ActiveLyricText(lines: lines, index: index, base: ink.secondary, fill: ink.primary)
                                .font(Theme.body(16))
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    if !lines[index].backing.isEmpty {
                        Text(lines[index].backing.joined(separator: " "))
                            .font(.system(size: 16 * CGFloat(MornyeLyricMotion.backingScale), weight: .semibold))
                            .foregroundColor(ink.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity)
                    }
                }
                .id(index)
                .transition(.opacity)
            }
        }
        .frame(minHeight: 46)
        .frame(maxWidth: .infinity)
        .animation(Motion.quick, value: index)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(Motion.quick) { page = .lyrics }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Open lyrics")
    }

    /// The lyrics or queue page over the player, with its own close key at the top.
    private func pageSheet(_ page: AppleMusicPage) -> some View {
        let insets = ScreenMetrics.safeAreaInsets
        return VStack(spacing: 0) {
            HStack {
                Color.clear.frame(width: Self.touch, height: Self.touch)
                Spacer()
                Text(page == .lyrics ? "Lyrics" : "Queue")
                    .letterSpacing(0.6)
                    .font(Theme.micro(11))
                    .textCase(.uppercase)
                    .foregroundColor(ink.secondary)
                Spacer()
                Button {
                    withAnimation(Motion.quick) { self.page = nil }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: Self.touch, height: Self.touch)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Close")
            }
            .frame(height: Self.touch)
            .padding(.top, insets.top)

            Group {
                switch page {
                case .lyrics: AppleMusicLyricsPage()
                case .queue: AppleMusicQueuePage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, max(insets.bottom, 12))
        }
        .padding(.horizontal, Self.gutter)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.6).ignoresSafeArea())
        .transition(.move(edge: .bottom))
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
                let scrubbing = scrubFraction != nil
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(ink.primary.opacity(0.26))
                        .frame(height: scrubbing ? 6 : 4)
                    Capsule()
                        .fill(ink.primary)
                        .frame(width: max(0, width * progress), height: scrubbing ? 6 : 4)
                    if scrubbing {
                        Circle()
                            .fill(ink.primary)
                            .frame(width: 12, height: 12)
                            .offset(x: max(0, min(width - 12, width * progress - 6)))
                    }
                }
                .frame(height: 24)
                .contentShape(Rectangle())
                .animation(Motion.quick, value: scrubbing)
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

    /// Five keys across the width: shuffle, back, play, forward, repeat. Play is the largest and
    /// sits at the centre, where the thumb rests.
    private var transport: some View {
        HStack(spacing: 0) {
            modeButton(symbol: "shuffle", active: player.shuffle) {
                player.shuffle.toggle()
            }
            .frame(maxWidth: .infinity)

            controlButton(symbol: "backward.fill", size: 28) { player.previous() }
                .frame(maxWidth: .infinity)

            playButton
                .frame(maxWidth: .infinity)

            controlButton(symbol: "forward.fill", size: 28) { player.next() }
                .frame(maxWidth: .infinity)

            modeButton(symbol: player.repeatMode.symbol, active: player.repeatMode != .off) {
                switch player.repeatMode {
                case .off: player.repeatMode = .all
                case .all: player.repeatMode = .one
                case .one: player.repeatMode = .off
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(height: 72)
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
                        .font(.system(size: 38, weight: .semibold))
                        // The play triangle sits optically right of centre; nudge it.
                        .offset(x: player.isPlaying ? 0 : 3)
                }
            }
            .frame(width: 72, height: 72)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
    }

    private func controlButton(symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 56, height: 56)
                .contentShape(Rectangle())
        }
    }

    private func modeButton(symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(active ? ink.primary : ink.tertiary)
                .frame(width: Self.touch, height: Self.touch)
                .contentShape(Rectangle())
        }
    }
}
