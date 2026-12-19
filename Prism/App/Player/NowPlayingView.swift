import AVKit
import SwiftUI

/// The player, in the shape of the record: a large cover with its own blur behind
/// it, and one panel holding everything you touch.
///
/// The cover is the biggest thing on the screen because the record is the point.
/// The controls sit in a single rounded panel underneath it — times flanking a
/// hairline scrubber, the title, the transport, and one row of quieter keys — so
/// nothing floats loose and nothing is oversized. Lyrics and the queue open over
/// the top from the three keys at the very bottom, which is where a thumb already
/// is.
struct NowPlayingView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var player: LocalPlayer

    var body: some View {
        PlayerBody()
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .ignoresSafeArea(edges: .bottom)
    }
}

// MARK: - Body

private struct PlayerBody: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var player: LocalPlayer
    @EnvironmentObject private var downloads: DownloadStore

    private enum Route { case lyrics, queue }

    @State private var route: Route?
    @State private var scrubFraction: Double?
    @State private var isClosing = false

    var body: some View {
        // Parked off-screen, the player builds nothing: the container keeps its
        // identity so nothing is unmounted mid-interaction, but the tree behind
        // it must not redraw five times a second for nobody.
        if app.showPlayer || isClosing {
            content
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private var content: some View {
        GeometryReader { geo in
            // The player draws under the status bar, so its own measurement
            // includes space the system owns. Subtract it before deciding
            // anything, or the footer hides behind the clock on an SE.
            let insets = ScreenMetrics.safeAreaInsets
            let usable = max(0, geo.size.height - insets.top - insets.bottom)
            let compact = usable < 640
            let side = compact ? 16.0 : 20.0
            let artSize = min(geo.size.width - side * 2, usable * (compact ? 0.42 : 0.44))

            ZStack {
                background
                if let track = player.current {
                    VStack(spacing: 0) {
                        grabBand
                        Spacer(minLength: compact ? 2 : 8)
                        artwork(track, size: artSize)
                        Spacer(minLength: compact ? 10 : 16)
                        panel(track, compact: compact)
                        Spacer(minLength: 0)
                        footer
                    }
                    .padding(.horizontal, side)
                    .padding(.top, insets.top)
                    .padding(.bottom, max(6, insets.bottom * 0.4))
                } else {
                    VStack(spacing: 10) {
                        Text("Nothing Playing")
                            .font(Theme.title(17))
                            .foregroundColor(Theme.textSecondary)
                        Button("Close") { close() }
                            .font(Theme.detail(13))
                            .foregroundColor(Theme.accent)
                    }
                }

                if let route {
                    routeView(route)
                        .transition(.move(edge: .trailing))
                        .zIndex(3)
                }
            }
        }
    }

    // MARK: - Background

    /// The cover, blurred far past legibility, with the existing tint over it.
    /// The tint was doing the work alone before; the blur gives it something to
    /// sit on, so the top of the screen belongs to the record instead of to a
    /// flat gradient.
    private var background: some View {
        let colors = player.palette.count >= 2 ? player.palette : LocalPlayer.fallbackPalette
        return ZStack {
            if let image = player.current?.artwork {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .blur(radius: 48)
                    .scaleEffect(1.35)
                    .opacity(0.55)
            }
            LinearGradient(
                colors: [
                    colors[0].opacity(0.55),
                    colors[1].opacity(0.72),
                    Theme.background.opacity(0.96),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            Color.black.opacity(0.28)
        }
        .ignoresSafeArea()
    }

    // MARK: - Cover

    private func artwork(_ track: Track, size: CGFloat) -> some View {
        ArtworkView(image: track.artwork, size: size, radius: 16)
            .shadow(color: .black.opacity(0.45), radius: 28, y: 16)
            .scaleEffect(player.isPlaying ? 1 : 0.96)
            .animation(.spring(response: 0.45, dampingFraction: 0.82), value: player.isPlaying)
    }

    // MARK: - Panel

    private func panel(_ track: Track, compact: Bool) -> some View {
        VStack(spacing: compact ? 10 : 12) {
            scrubber

            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.system(size: compact ? 22 : 25, weight: .bold))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(subtitle(track))
                    .font(.system(size: compact ? 14 : 15, weight: .regular))
                    .foregroundColor(Theme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .transaction { $0.animation = nil }

            transport(compact: compact)
            lowerKeys(track)
        }
        .padding(.horizontal, compact ? 14 : 16)
        .padding(.vertical, compact ? 12 : 14)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Theme.panel.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color.white.opacity(0.06), lineWidth: 1)
                )
        )
    }

    private func subtitle(_ track: Track) -> String {
        track.album.isEmpty ? track.artistKey : "\(track.artistKey) — \(track.album)"
    }

    /// The scrubber from the reference: elapsed on the left, what is left on the
    /// right, a hairline between them and no knob to grab. A knob that small was
    /// never hittable anyway; the whole line is the target.
    private var scrubber: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                let fraction = scrubFraction ?? player.progress
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.22)).frame(height: 4)
                    Capsule().fill(Theme.textPrimary).frame(width: max(0, width * fraction), height: 4)
                }
                .frame(height: 18)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            scrubFraction = min(max(0, Double(value.location.x / width)), 1)
                        }
                        .onEnded { _ in
                            if let fraction = scrubFraction {
                                player.seek(to: fraction * player.duration)
                            }
                            scrubFraction = nil
                        }
                )
            }
            .frame(height: 18)

            HStack {
                Text(Fmt.time(scrubFraction.map { $0 * player.duration } ?? player.currentTime))
                Spacer()
                Text("-" + Fmt.time(max(0, player.duration - (scrubFraction.map { $0 * player.duration } ?? player.currentTime))))
            }
            .font(Theme.mono(10))
            .foregroundColor(Theme.textTertiary)
        }
    }

    /// Transport on the left of the row, modes on the right — the reference's
    /// arrangement, and the one that keeps the play key where the thumb rests.
    private func transport(compact: Bool) -> some View {
        HStack(spacing: 0) {
            KeyButton(systemImage: "backward.fill", size: compact ? 26 : 28) { player.previous() }
                .frame(maxWidth: .infinity)

            if player.isPreparing {
                ProgressView()
                    .scaleEffect(1.1)
                    .frame(width: compact ? 56 : 60, height: compact ? 56 : 60)
                    .frame(maxWidth: .infinity)
            } else {
                KeyButton(
                    systemImage: player.isPlaying ? "pause.fill" : "play.fill",
                    size: compact ? 56 : 60,
                    filled: true
                ) { player.togglePlayPause() }
                .frame(maxWidth: .infinity)
            }

            KeyButton(systemImage: "forward.fill", size: compact ? 26 : 28) { player.next() }
                .frame(maxWidth: .infinity)

            HStack(spacing: 8) {
                modeKey(
                    symbol: "shuffle",
                    active: player.shuffle,
                    size: compact ? 42 : 46
                ) { player.shuffle.toggle() }

                modeKey(
                    symbol: player.repeatMode.symbol,
                    active: player.repeatMode != .off,
                    size: compact ? 42 : 46
                ) {
                    switch player.repeatMode {
                    case .off: player.repeatMode = .all
                    case .all: player.repeatMode = .one
                    case .one: player.repeatMode = .off
                    }
                }
            }
            .padding(.leading, compact ? 6 : 10)
        }
        .frame(maxWidth: .infinity)
    }

    /// The row under the transport: where the sound is going, whether this track
    /// is kept offline, and the menu that holds everything quieter.
    private func lowerKeys(_ track: Track) -> some View {
        HStack(spacing: 10) {
            AudioRouteButton()
                .frame(height: 38)
                .background(
                    Capsule().fill(Color.white.opacity(0.08))
                        .overlay(Capsule().stroke(Color.white.opacity(0.06), lineWidth: 1))
                )
                .clipShape(Capsule())
                .frame(maxWidth: .infinity)

            Button {
                if downloads.isDownloaded(track) {
                    downloads.remove(track)
                } else {
                    downloads.download([track])
                }
            } label: {
                Image(systemName: downloads.isDownloaded(track) ? "arrow.down.circle.fill" : "arrow.down.circle")
                    .font(.system(size: 21, weight: .regular))
                    .foregroundColor(downloads.isDownloaded(track) ? Theme.accent : Theme.textSecondary)
                    .frame(width: 44, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Section {
                    Text(track.techLine)
                }
                Menu("Equalizer") {
                    ForEach(EqualizerPresets.all) { preset in
                        Button(preset.name) { player.equalizerPresetID = preset.id }
                    }
                }
                if player.sleepTimerActive {
                    if let minutes = player.sleepRemainingMinutes {
                        Text("Stops in \(minutes) min")
                    } else {
                        Text("Stops at end of track")
                    }
                    Button("Cancel Sleep Timer", role: .destructive) { player.clearSleepTimer() }
                } else {
                    Menu("Sleep Timer") {
                        Button("15 Minutes") { player.setSleep(minutes: 15) }
                        Button("30 Minutes") { player.setSleep(minutes: 30) }
                        Button("45 Minutes") { player.setSleep(minutes: 45) }
                        Button("1 Hour") { player.setSleep(minutes: 60) }
                        Button("End of Track") { player.setSleepEndOfTrack() }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 21, weight: .regular))
                    .foregroundColor(Theme.textSecondary)
                    .frame(width: 44, height: 38)
                    .contentShape(Rectangle())
            }
        }
    }

    /// The footer in the reference's shape: queue, close, lyrics — the three
    /// things a thumb reaches for while the screen is already busy.
    private var footer: some View {
        HStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { route = .queue }
            } label: {
                footerKey("list.bullet", active: !player.upNext.isEmpty)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)

            Button(action: close) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundColor(Theme.textSecondary)
                    .frame(width: 64, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)

            Button {
                withAnimation(.easeInOut(duration: 0.2)) { route = .lyrics }
            } label: {
                footerKey("quote.bubble", active: player.lyrics != nil)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
        }
        .frame(height: 46)
        .padding(.top, 2)
    }

    private func footerKey(_ symbol: String, active: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 19, weight: .regular))
            .foregroundColor(active ? Theme.accent : Theme.textSecondary)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private func modeKey(symbol: String, active: Bool, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(active ? Theme.background : Theme.textSecondary)
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(active ? Color.white.opacity(0.92) : Color.white.opacity(0.10))
                )
        }
        .buttonStyle(PressShrinkStyle())
    }

    // MARK: - Routes

    @ViewBuilder
    private func routeView(_ route: Route) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { self.route = nil }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                        Text(route == .lyrics ? "Lyrics" : "Queue")
                            .font(Theme.micro(11))
                            .tracking(1)
                    }
                    .foregroundColor(Theme.textSecondary)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                if route == .queue, !player.upNext.isEmpty {
                    Button("Clear") { player.clearUpNext() }
                        .font(Theme.micro(10))
                        .foregroundColor(Theme.accent)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12 + ScreenMetrics.topInset)

            if route == .lyrics {
                lyricsPage
            } else {
                queuePage
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(background.ignoresSafeArea())
    }

    @ViewBuilder
    private var lyricsPage: some View {
        if let document = player.lyrics, !document.lines.isEmpty {
            LyricsPanelView(
                document: document,
                focusIndex: player.focusLineIndex,
                tint: player.palette.first ?? Theme.accent,
                onSeek: { player.seek(to: $0) }
            )
            .padding(.horizontal, 22)
            .padding(.bottom, 10)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "quote.bubble")
                    .font(.system(size: 24))
                    .foregroundColor(Theme.textTertiary)
                Text("No lyrics for this track")
                    .font(Theme.title(15))
                    .foregroundColor(Theme.textSecondary)
                Text(player.onlineLyricsEnabled
                     ? "Embedded lyrics, a .lrc beside the audio, or LRCLIB when the network is up."
                     : "Embedded lyrics and .lrc files only. Online lyrics are switched off.")
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textTertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)

                if !player.onlineLyricsEnabled {
                    Button {
                        player.onlineLyricsEnabled = true
                    } label: {
                        Text("SEARCH ONLINE")
                            .font(Theme.micro(10))
                            .tracking(1.2)
                            .foregroundColor(Theme.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .panel(radius: 8, fill: Theme.panel)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var queuePage: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                ForEach(Array(player.queue.enumerated()), id: \.element.id) { index, track in
                    queueRow(track: track, index: index)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 20)
        }
    }

    private func queueRow(track: Track, index: Int) -> some View {
        let isCurrent = index == player.queueIndex
        return HStack(spacing: 10) {
            ArtworkView(image: track.artwork, size: 42, radius: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title)
                    .font(Theme.title(14))
                    .foregroundColor(isCurrent ? Theme.accent : Theme.textPrimary)
                    .lineLimit(1)
                Text(track.artistKey)
                    .font(Theme.body(11))
                    .foregroundColor(Theme.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(Fmt.time(track.duration))
                .font(Theme.mono(9))
                .foregroundColor(Theme.textTertiary)
            if isCurrent {
                Image(systemName: "waveform")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.accent)
            } else {
                Button {
                    player.removeFromQueue(at: index)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(Theme.textTertiary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .onTapGesture { player.jump(to: index) }
    }

    // MARK: - Grab

    private var grabBand: some View {
        ZStack(alignment: .top) {
            // The card does **not** follow the finger, and that is the fix.
            // It used to offset itself by the reported translation — but the
            // handle lives inside that offset view, so the view moved with the
            // touch and `translation(in: pan.view)` measured almost nothing.
            // The threshold was never reached, so the swipe always sprang back.
            // Letting go now dismisses through `close()`, which is the same
            // spring as the tap: one animation, two ways in.
            PullDownHandle(
                onEnded: { translation, velocity in
                    let travel = translation + velocity * 0.12
                    if travel > 70 || velocity > 700 {
                        close()
                    }
                },
                onTap: { close() }
            )
            Capsule()
                .fill(Color.white.opacity(0.45))
                .frame(width: 34, height: 4)
                .padding(.top, 6)
                .allowsHitTesting(false)
        }
        .frame(height: 22)
    }

    // MARK: - Close

    /// Dismissal is deferred by one runloop turn. Removing the view that owns
    /// the gesture inside the gesture's own callback is a crash on iOS 15.
    private func close() {
        guard !isClosing else { return }
        isClosing = true
        route = nil
        DispatchQueue.main.async {
            app.showPlayer = false
            isClosing = false
        }
    }
}

// MARK: - Output route

/// The system's own route picker, wearing this app's shape.
///
/// It has to be the system control: the list of outputs, and the act of switching
/// to one, belong to iOS. Wrapping it is the difference between a button that
/// works everywhere and a menu that pretends to.
struct AudioRouteButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = UIColor(Theme.textSecondary)
        view.activeTintColor = UIColor(Theme.accent)
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = UIColor(Theme.textSecondary)
        uiView.activeTintColor = UIColor(Theme.accent)
    }
}
