import SwiftUI

/// The player. BitChord's layout, not Crest's: artwork high and centred, the
/// titles under it, a hairline scrubber, a transport row with the play key
/// flanked by shuffle and repeat, and a row of small icon keys at the bottom.
///
/// Lyrics and the queue are **pushed** — they take the whole screen. Nothing
/// lives in a strip at the bottom, and nothing is a sheet.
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

    /// What is covering the player. Full screen, as asked, but rendered by the
    /// player itself: a `NavigationView` torn down while a gesture is live is
    /// the thing that crashed on close.
    private enum Route { case lyrics, queue }

    @State private var route: Route?
    @State private var scrubFraction: Double?
    @State private var isClosing = false

    var body: some View {
        // Parked off-screen, the player builds nothing: the container keeps its
        // identity so nothing is ever unmounted mid-interaction, but the tree
        // behind it must not redraw five times a second for nobody.
        if app.showPlayer || isClosing {
            content
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private var content: some View {
        GeometryReader { geo in
        // The SE is 320 x 568. A 208pt cover plus the fixed rows is taller than
        // the screen, which is why the footer went off the bottom. Everything
        // below is derived from the height we actually have.
        // The player draws under the status bar, so its own measurement includes
        // the space the system owns. Subtract it before deciding anything, or
        // the layout is 20 points too tall on an SE and the handle hides behind
        // the clock.
        let insets = ScreenMetrics.safeAreaInsets
        let usable = max(0, geo.size.height - insets.top - insets.bottom)
        let compact = usable < 640
        let artSize = min(geo.size.width - 96, compact ? usable * 0.30 : 208)
        let sidePadding: CGFloat = compact ? 14 : 18

        ZStack {
            background
            if let track = player.current {
                VStack(spacing: 0) {
                    grabBand
                    Spacer(minLength: compact ? 4 : 2)
                    artwork(track, size: artSize)
                    Spacer(minLength: compact ? 8 : 6)
                    titles(track)
                        .padding(.top, compact ? 8 : 12)
                    scrubber
                        .padding(.top, compact ? 7 : 10)
                    transport
                        .padding(.top, compact ? 2 : 6)
                    keys
                        .padding(.top, compact ? 4 : 10)
                    if let error = player.lastError {
                        Text(error)
                            .font(Theme.mono(8))
                            .foregroundColor(Theme.accent.opacity(0.9))
                            .lineLimit(compact ? 2 : 1)
                            .padding(.top, compact ? 3 : 6)
                    }
                    Spacer(minLength: compact ? 4 : 6)
                }
                .padding(.horizontal, sidePadding)
                .padding(.top, insets.top)
                .padding(.bottom, 8 + insets.bottom)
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

    /// Full-screen lyrics or queue, with a back chevron. Same content as the
    /// pushed screens used to have, minus the navigation controller.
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
            .padding(.horizontal, 20)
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
            ArtworkView(image: track.artwork, size: 38, radius: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title)
                    .font(Theme.title(13))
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

    private var background: some View {
        let colors = player.palette.count >= 2 ? player.palette : LocalPlayer.fallbackPalette
        return LinearGradient(
            colors: [colors[0].opacity(0.9), colors[1].opacity(0.95), Theme.background],
            startPoint: .top,
            endPoint: .bottom
        )
        .overlay(Color.black.opacity(0.3))
        .ignoresSafeArea()
    }

    // MARK: - Pieces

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
                    // A flick counts even when the finger barely moved: 0.12 s
                    // of travel in the direction it was already going.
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
        .frame(height: 26)
    }

    private func artwork(_ track: Track, size: CGFloat) -> some View {
        ArtworkView(image: track.artwork, size: size, radius: 12)
            .shadow(color: .black.opacity(0.5), radius: 24, y: 14)
            .scaleEffect(player.isPlaying ? 1 : 0.95)
            .animation(.spring(response: 0.45, dampingFraction: 0.8), value: player.isPlaying)
    }

    private func titles(_ track: Track) -> some View {
        VStack(spacing: 2) {
            Text(track.title)
                .font(Theme.title(18))
                .foregroundColor(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(track.artistKey)
                .font(Theme.body(13))
                .foregroundColor(Theme.textSecondary)
                .lineLimit(1)
            Text(track.techLine.uppercased())
                .font(Theme.mono(8))
                .tracking(0.9)
                .foregroundColor(Theme.textTertiary)
                .lineLimit(1)
                .padding(.top, 1)
        }
        .frame(maxWidth: .infinity)
        .transaction { $0.animation = nil }
    }

    /// Hairline scrubber with a small thumb, exactly as specified, over the
    /// track's own waveform.
    private var scrubber: some View {
        VStack(spacing: 3) {
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                let fraction = scrubFraction ?? player.progress
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.2)).frame(height: 2)
                    Capsule().fill(Theme.textPrimary).frame(width: max(0, width * fraction), height: 2)
                    Circle()
                        .fill(Theme.textPrimary)
                        .frame(width: 9, height: 9)
                        .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                        .offset(x: max(0, width * fraction) - 4.5)
                }
                .frame(height: 16)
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
            .frame(height: 30)

            HStack {
                Text(Fmt.time(scrubFraction.map { $0 * player.duration } ?? player.currentTime))
                Spacer()
                Text("-" + Fmt.time(max(0, player.duration - (scrubFraction.map { $0 * player.duration } ?? player.currentTime))))
            }
            .font(Theme.mono(9))
            .foregroundColor(Theme.textTertiary)
        }
    }

    /// BitChord puts shuffle and repeat either side of the transport; the play
    /// key is the only large control on the screen.
    private var transport: some View {
        HStack(spacing: 0) {
            smallKey("shuffle", active: player.shuffle) {
                player.shuffle.toggle()
            }
            .frame(maxWidth: .infinity)

            KeyButton(systemImage: "backward.fill", size: 40) { player.previous() }
                .frame(maxWidth: .infinity)

            if player.isPreparing {
                // Nothing to play yet: a spinner in the play key's place, in the
                // same 58pt slot so the row does not reflow when it resolves.
                ProgressView()
                    .scaleEffect(1.1)
                    .frame(width: 58, height: 58)
                    .frame(maxWidth: .infinity)
            } else {
                KeyButton(
                    systemImage: player.isPlaying ? "pause.fill" : "play.fill",
                    size: 58,
                    filled: true
                ) { player.togglePlayPause() }
                .frame(maxWidth: .infinity)
            }

            KeyButton(systemImage: "forward.fill", size: 40) { player.next() }
                .frame(maxWidth: .infinity)

            smallKey(player.repeatMode.symbol, active: player.repeatMode != .off) {
                switch player.repeatMode {
                case .off: player.repeatMode = .all
                case .all: player.repeatMode = .one
                case .one: player.repeatMode = .off
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    /// The bottom row: four small icon keys. Lyrics and the queue push.
    private var keys: some View {
        HStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { route = .lyrics }
            } label: {
                keyLabel("quote.bubble", active: player.lyrics != nil)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)

            Button {
                withAnimation(.easeInOut(duration: 0.2)) { route = .queue }
            } label: {
                keyLabel("list.bullet", active: !player.upNext.isEmpty)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)

            Menu {
                ForEach(EqualizerPresets.all) { preset in
                    Button(preset.name) { player.equalizerPresetID = preset.id }
                }
            } label: {
                keyLabel("slider.horizontal.3", active: player.equalizerPresetID != "flat")
            }
            .frame(maxWidth: .infinity)

            Menu {
                if player.sleepTimerActive {
                    if let minutes = player.sleepRemainingMinutes {
                        Text("Stops in \(minutes) min")
                    } else {
                        Text("Stops at end of track")
                    }
                    Button("Cancel Sleep Timer", role: .destructive) { player.clearSleepTimer() }
                } else {
                    Button("15 Minutes") { player.setSleep(minutes: 15) }
                    Button("30 Minutes") { player.setSleep(minutes: 30) }
                    Button("45 Minutes") { player.setSleep(minutes: 45) }
                    Button("1 Hour") { player.setSleep(minutes: 60) }
                    Button("End of Track") { player.setSleepEndOfTrack() }
                }
            } label: {
                keyLabel(player.sleepTimerActive ? "moon.zzz.fill" : "moon.zzz", active: player.sleepTimerActive)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    private func keyLabel(_ symbol: String, active: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .medium))
            .foregroundColor(active ? Theme.accent : Theme.textSecondary)
            .frame(width: 40, height: 34)
            .contentShape(Rectangle())
    }

    private func smallKey(_ symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(active ? Theme.accent : Theme.textSecondary)
                .frame(width: 40, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Close

    /// Dismissal is deferred by one runloop turn. Removing the view that owns
    /// the gesture inside the gesture's own callback is a crash on iOS 15.
    /// The card slides away because RootShell offsets it; nothing is unmounted.
    /// Deferred one runloop turn so the state change never lands inside the
    /// gesture's own callback.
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
