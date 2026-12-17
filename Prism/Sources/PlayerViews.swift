import SwiftUI
import MediaPlayer

// MARK: - Full-screen player

/// The expanded player, replicated from the user's Apple Music screenshot
/// (absolute reference): drag handle, large artwork, title + ••• row,
/// scrubber, lean transport controls, system volume bar, and a bare-icon
/// bottom bar (lyrics · AirPlay route · queue). Sleep timer lives in the
/// ••• menu. Sized for the 4-inch iPhone SE first.
struct FullNowPlayingView: View {
    @ObservedObject var engine: MusicEngine
    /// Closes the player. Hosted as a sliding card over the shell there is no
    /// presentation to dismiss, so the shell injects its own close.
    @Environment(\.closePlayer) var dismiss

    @AppStorage(AppearanceSettings.backgroundStyleKey)
    private var backgroundStyleRaw = PlayerBackgroundStyle.blurred.rawValue
    @AppStorage(AppearanceSettings.amoledKey)
    private var amoled = false
    @AppStorage(AppearanceSettings.lyricsStyleKey)
    private var lyricsStyleRaw = LyricsDisplayStyle.apple.rawValue

    @State private var showLyrics = false
    @State private var showQueue = false
    @State private var isScrubbing = false
    @State private var scrubValue: TimeInterval = 0
    @State private var dragOffset: CGFloat = 0

    private var backgroundStyle: PlayerBackgroundStyle {
        PlayerBackgroundStyle(rawValue: backgroundStyleRaw) ?? .blurred
    }
    private var lyricsStyle: LyricsDisplayStyle {
        LyricsDisplayStyle(rawValue: lyricsStyleRaw) ?? .apple
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                PlayerBackground(
                    style: backgroundStyle,
                    amoled: amoled,
                    artwork: engine.nowPlayingArtwork,
                    blurArtwork: engine.nowPlayingArtworkSmall,
                    average: engine.nowPlayingAverageColor,
                    palette: engine.nowPlayingPalette,
                    dimmed: showLyrics
                )
                .ignoresSafeArea()
                // The grab band at the very top: pull anywhere along it,
                // the whole card — backdrop included — follows.
                .overlay(grabBand, alignment: .top)

                if let track = engine.currentTrack {
                    VStack(spacing: 0) {
                        dragHandleBar
                        if showLyrics {
                            LyricsListView(engine: engine, style: lyricsStyle)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            playerBody(track: track, geo: geo)
                        }
                        bottomBar
                    }
                    .padding(.horizontal, 20)
                    .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    VStack {
                        Spacer()
                        Text("Nothing Playing")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.6))
                        Spacer()
                    }
                }
            }
            .offset(y: dragOffset)
        }
        .onChange(of: showLyrics) { open in
            // Lyrics are only fetched when the user actually asks for them.
            if open { engine.ensureLyricsForCurrentTrack() }
        }
        .onChange(of: engine.currentTrack?.id) { _ in
            if showLyrics { engine.ensureLyricsForCurrentTrack() }
        }
        .onChange(of: engine.currentTrack) { track in
            if track == nil { dismiss() }
        }
        .sheet(isPresented: $showQueue) {
            QueuePanel(engine: engine)
        }
        // The player is always a dark, artwork-driven surface — keep the
        // status bar readable even when the app chrome theme is light.
        .preferredColorScheme(.dark)
    }

    // MARK: - Pull-to-close

    /// Invisible strip across the top of the card (handle + artwork headroom).
    /// Everything below it — scrubber, lyrics, queue — keeps its own gestures.
    private var grabBand: some View {
        Color.clear
            .frame(height: 30)
            .contentShape(Rectangle())
            .gesture(pullGesture)
            .accessibilityHidden(true)
    }

    private var pullGesture: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard value.translation.height > 0,
                      abs(value.translation.height) > abs(value.translation.width)
                else { return }
                dragOffset = value.translation.height
            }
            .onEnded { value in
                let travel = value.translation.height + value.predictedEndTranslation.height * 0.4
                if travel > 110 {
                    dismiss()
                } else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
                        dragOffset = 0
                    }
                }
            }
    }

    // MARK: - Drag handle (the "apple style bar": tap or swipe down to close)

    private var dragHandleBar: some View {
        Capsule()
            .fill(Color.white.opacity(0.4))
            .frame(width: 40, height: 5)
            .padding(.top, 8)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { dismiss() }
            .gesture(
                DragGesture()
                    .onChanged { value in
                        dragOffset = max(0, value.translation.height)
                    }
                    .onEnded { value in
                        let travel = value.translation.height + value.predictedEndTranslation.height * 0.5
                        if travel > 90 {
                            dismiss()
                        } else {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                dragOffset = 0
                            }
                        }
                    }
            )
            .accessibilityLabel("Close player")
            .accessibilityHint("Swipe down or tap the bar")
    }

    // MARK: - Player body (screenshot layout)

    private func playerBody(track: TrackItem, geo: GeometryProxy) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 2)

            HStack {
                Spacer()
                ArtView(track: track, size: min(geo.size.width - 44, geo.size.height * 0.44), radius: 14)
                    .scaleEffect(engine.isPlaying ? 1.0 : 0.92)
                    .animation(.spring(response: 0.45, dampingFraction: 0.75), value: engine.isPlaying)
                    .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
                    // Pulling the artwork down closes the card too (donor
                    // behaviour); it has no other drag of its own.
                    .gesture(pullGesture)
                Spacer()
            }

            Spacer(minLength: 6)

            // Title row: track info (marquee when long) left, ••• (sleep
            // timer) right.
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    MarqueeText(
                        text: track.title,
                        font: .system(size: 20, weight: .bold),
                        color: .white,
                        height: 26
                    )
                    MarqueeText(
                        text: track.artist,
                        font: .system(size: 15),
                        color: .white.opacity(0.65),
                        height: 20
                    )
                }
                Spacer(minLength: 4)
                moreMenu
            }
            .padding(.bottom, 10)

            scrubber(track: track)

            controls
                .padding(.top, 4)

            volumeBar
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Sleep timer lives here now that the bottom bar mirrors Apple Music.
    private var moreMenu: some View {
        Menu {
            if let end = engine.sleepTimerEndsAt {
                Text("Stops in \(remainingMinutes(until: end))")
                Button("Cancel Sleep Timer", role: .destructive) { engine.clearSleepTimer() }
            } else if engine.sleepEndOfTrack {
                Text("Stops at end of track")
                Button("Cancel Sleep Timer", role: .destructive) { engine.clearSleepTimer() }
            } else {
                Text("Sleep Timer")
                Button("15 Minutes") { engine.setSleepTimer(minutes: 15) }
                Button("30 Minutes") { engine.setSleepTimer(minutes: 30) }
                Button("45 Minutes") { engine.setSleepTimer(minutes: 45) }
                Button("1 Hour") { engine.setSleepTimer(minutes: 60) }
                Button("End of Track") { engine.setSleepEndOfTrack(true) }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 36, height: 36)
        }
        .accessibilityLabel("More options, sleep timer")
    }

    private func scrubber(track: TrackItem) -> some View {
        let duration = max(track.duration, 1)
        return VStack(spacing: 2) {
            // Apple-exact hairline scrubber (small thumb, track swells
            // while dragging). The binding maps seconds <-> 0...1 and while
            // scrubbing shows the drag value instead of fighting the 4 Hz
            // timer updates.
            HairlineSlider(
                value: Binding(
                    get: { (isScrubbing ? scrubValue : engine.currentTime) / duration },
                    set: { scrubValue = $0 * duration }
                ),
                onEditingChanged: { editing in
                    if editing {
                        scrubValue = engine.currentTime
                        isScrubbing = true
                    } else {
                        engine.seek(to: scrubValue)
                        isScrubbing = false
                    }
                }
            )
            .accessibilityLabel("Playback position")

            HStack {
                Text(fmt(isScrubbing ? scrubValue : engine.currentTime))
                Spacer()
                Text("-" + fmt(max(0, track.duration - (isScrubbing ? scrubValue : engine.currentTime))))
            }
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundColor(.white.opacity(0.55))
        }
    }

    private var controls: some View {
        // Donor proportions: skip 36 / play 50 with generous touch frames,
        // flexible spacers so the row centers at any width.
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            Button(action: { engine.previousTrack() }) {
                Image(systemName: "backward.fill")
                    .font(.system(size: 36))
                    .foregroundColor(.white)
                    .frame(width: 60, height: 60)
            }
            .accessibilityLabel("Previous track")

            Spacer(minLength: 0)
            Button(action: { engine.togglePlayPause() }) {
                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 50))
                    .foregroundColor(.white)
                    .frame(width: 68, height: 68)
            }
            .accessibilityLabel(engine.isPlaying ? "Pause" : "Play")

            Spacer(minLength: 0)
            Button(action: { engine.nextTrack() }) {
                Image(systemName: "forward.fill")
                    .font(.system(size: 36))
                    .foregroundColor(.white)
                    .frame(width: 60, height: 60)
            }
            .accessibilityLabel("Next track")

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
        .buttonStyle(GlyphPressButtonStyle())
    }

    /// System volume row — the real MPVolumeView slider with speaker icons,
    /// exactly like the screenshot.
    private var volumeBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.7))
            SystemVolumeSlider()
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.7))
        }
        .padding(.vertical, 2)
    }

    // MARK: - Bottom bar (donor action row: lyrics · output pill · queue)

    private var bottomBar: some View {
        HStack(spacing: 8) {
            // Lyrics glyph (donor BottomGlyph): lit while the pane is open.
            Button(action: { withAnimation(.easeInOut(duration: 0.25)) { showLyrics.toggle() } }) {
                Image(systemName: showLyrics ? "quote.bubble.fill" : "quote.bubble")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundColor(.white.opacity(showLyrics ? 1 : 0.75))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.white.opacity(showLyrics ? 0.2 : 0)))
                    .contentShape(Circle())
            }
            .accessibilityLabel(showLyrics ? "Hide lyrics" : "Show lyrics")
            .accessibilityAddTraits(showLyrics ? .isSelected : [])
            .animation(.easeOut(duration: 0.2), value: showLyrics)

            Spacer(minLength: 8)

            // Output pill (donor): the route picker inside the capsule.
            Pill {
                RoutePickerButton()
                    .frame(width: 64, height: 44)
            }
            .accessibilityLabel("AirPlay and audio routes")

            Spacer(minLength: 8)

            Button(action: { showQueue = true }) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundColor(.white.opacity(showQueue ? 1 : 0.75))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.white.opacity(showQueue ? 0.2 : 0)))
                    .contentShape(Circle())
            }
            .accessibilityLabel("Queue")
            .accessibilityAddTraits(showQueue ? .isSelected : [])
            .animation(.easeOut(duration: 0.2), value: showQueue)
        }
        .padding(.top, 6)
        .padding(.bottom, 12)
    }

    private func remainingMinutes(until date: Date) -> String {
        // Ceil to the next whole minute so "30m" shows until it's really done.
        let minutes = max(1, Int((date.timeIntervalSinceNow + 59) / 60))
        return "\(minutes)m"
    }

    private func fmt(_ sec: TimeInterval) -> String {
        String(format: "%d:%02d", Int(sec) / 60, Int(sec) % 60)
    }
}

// MARK: - Donor primitives (BitChord PlayerControls)

/// A glyph that dips when pressed with a soft disc behind it (donor:
/// PlayerGlyphButtonStyle).
struct GlyphPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Circle()
                    .fill(Color.white.opacity(configuration.isPressed ? 0.12 : 0))
                    .padding(6)
            )
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

/// Several controls joined into one capsule by hairlines (donor: Pill).
struct Pill<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 0) { content }
            .frame(height: 44)
            .background(Capsule().fill(Color.white.opacity(0.12)))
            .clipShape(Capsule())
    }
}

struct PillDivider: View {
    var body: some View {
        Rectangle().fill(Color.white.opacity(0.2)).frame(width: 1, height: 44)
    }
}

/// One segment of a pill: icon only, lit when its mode is on (donor:
/// PillSegment).
struct PillSegment: View {
    let symbol: String
    var highlighted: Bool
    var width: CGFloat
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .foregroundColor(.white.opacity(highlighted ? 1 : 0.75))
                .frame(width: width, height: 44)
                .background(Color.white.opacity(highlighted ? 0.14 : 0))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(highlighted ? .isSelected : [])
        .animation(.easeOut(duration: 0.2), value: highlighted)
    }
}

// MARK: - Lyrics list (Apple Music smoothness + Mornye motion, per style)

/// Left-aligned, uniformly bold lines: the active line is painted white
/// while the rest stay dimmed — no per-line size changes.
///
/// Motion is ported from the reference implementations:
/// - `.apple`: 0.2s cubic-bezier(0.61, 1, 0.88, 1) color crossfade (the
///   exact line transition curve from the Spicy Lyrics/Apple-like animator)
///   and a smooth, barely-bouncy scroll spring.
/// - `.mornye`: Mornye's soft 550ms critically-damped scroll (settles with
///   no overshoot) plus its staggered per-row settle spring — rows near the
///   active line ease into place with a distance-based delay.
struct LyricsListView: View {
    @ObservedObject var engine: MusicEngine
    let style: LyricsDisplayStyle

    private var fontSize: CGFloat {
        switch style {
        case .apple: return 25
        case .mornye: return 19
        case .simple: return 18
        }
    }
    private var weight: Font.Weight { style == .apple ? .heavy : .bold }
    private var lineSpacing: CGFloat {
        switch style {
        case .apple: return 18
        case .mornye: return 13
        case .simple: return 8 // line height ≈ 1.45 (18pt type + 8)
        }
    }
    private var dimOpacity: Double { style == .apple ? 0.4 : 0.45 }

    var body: some View {
        if style == .apple {
            // The default style is the BitChord-iOS panel (GPL-3.0 port,
            // personal use): line-timed falloff dim/blur, active-line glow,
            // run-up scroll and the staggered row fan.
            BitChordLyricsPanel(engine: engine)
        } else {
            legacyBody
        }
    }

    /// The Mornye and Simple Lyrics styles, kept as built in earlier rounds.
    private var legacyBody: some View {
        let activeIndex = engine.activeLyricIndex
        return ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: lineSpacing) {
                    if engine.isLoadingLyrics {
                        VStack(spacing: 10) {
                            ProgressView().tint(.white)
                            Text("Loading lyrics…")
                                .font(.subheadline)
                                .foregroundColor(.white.opacity(0.55))
                        }
                        .padding(.top, 40)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else if engine.syncedLyrics.isEmpty {
                        Text("No lyrics available for this track")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.55))
                            .padding(.top, 40)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(0..<engine.syncedLyrics.count, id: \.self) { idx in
                            let line = engine.syncedLyrics[idx]
                            let active = activeIndex == idx
                            let rawDistance = activeIndex.map { abs(idx - $0) } ?? 0
                            let distance = min(rawDistance, 4)
                            Text(line.text)
                                .font(.system(size: fontSize, weight: style == .simple ? (active ? .black : .bold) : weight))
                                .foregroundColor(lineColor(active: active, rawDistance: rawDistance))
                                // Simple-Lyrics: inactive lines blur with
                                // distance (sigma 2.5/step, capped at 8).
                                .blur(radius: simpleBlur(active: active, rawDistance: rawDistance))
                                .multilineTextAlignment(.leading)
                                // Per-style line cross-fade (reference curves).
                                .animation(lineTransition, value: active)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                // Mornye staggered settle: rows ease toward
                                // their offset with a distance-based delay.
                                .offset(y: settleOffset(distance: distance, active: active))
                                .animation(settleAnimation(distance: distance), value: active)
                                .id(idx)
                                .onTapGesture {
                                    // Plain (untimed) lyrics have no position to seek to.
                                    if line.isTimed { engine.seek(to: line.time) }
                                }
                        }
                    }
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 2)
            }
            // Simple-Lyrics dissolves the pane's top/bottom edges (fade
            // extent 0.16) instead of cutting lines hard at the viewport.
            .mask(lyricsMask)
            .onChange(of: activeIndex) { target in
                if let t = target {
                    withAnimation(scrollAnimation) {
                        proxy.scrollTo(t, anchor: .center)
                    }
                }
            }
        }
    }

    private func settleOffset(distance: Int, active: Bool) -> CGFloat {
        guard style == .mornye, !active else { return 0 }
        return CGFloat(distance) * 1.5
    }

    private func settleAnimation(distance: Int) -> Animation {
        guard style == .mornye else { return .easeInOut(duration: 0.15) }
        return .spring(response: 0.8, dampingFraction: 0.9)
            .delay(Double(distance) * 0.05)
    }

    private var scrollAnimation: Animation {
        switch style {
        case .apple:
            // Smooth with a hint of life, almost no bounce.
            return .spring(response: 0.5, dampingFraction: 0.95)
        case .mornye, .simple:
            // Mornye's soft spring: 550ms, critically damped, no overshoot.
            // Simple-Lyrics scrolls with the same no-overshoot feel.
            return .spring(response: 0.55, dampingFraction: 1.0)
        }
    }

    // MARK: - Simple-Lyrics style (ported from the Flutter reference)

    /// Line cross-fade per style: Apple's reference curve, Mornye's quick
    /// 150ms, Simple-Lyrics' 360ms easeOutCubic (its 340/380/420ms family).
    private var lineTransition: Animation {
        switch style {
        case .apple: return .timingCurve(0.61, 1, 0.88, 1, duration: 0.2)
        case .mornye: return .easeInOut(duration: 0.15)
        // easeOutCubic as a timing curve (SwiftUI has no easeOutCubic
        // convenience; control points are the standard CSS curve).
        case .simple: return .timingCurve(0.215, 0.61, 0.355, 1, duration: 0.36)
        }
    }

    private func lineColor(active: Bool, rawDistance: Int) -> Color {
        guard style == .simple else {
            return active ? .white : .white.opacity(dimOpacity)
        }
        if active { return .white.opacity(0.95) }
        // No active line yet (untimed lyrics): keep everything readable.
        guard engine.activeLyricIndex != nil else { return .white.opacity(0.85) }
        // Reference: edge fade = 1 - distance/15 over a ~0.35 white base.
        let edgeFade = max(0, 1 - Double(rawDistance) / 15)
        return .white.opacity(0.1 + 0.45 * edgeFade)
    }

    private func simpleBlur(active: Bool, rawDistance: Int) -> CGFloat {
        guard style == .simple, !active, engine.activeLyricIndex != nil else { return 0 }
        return min(CGFloat(rawDistance) * 2.5, 8)
    }

    @ViewBuilder private var lyricsMask: some View {
        if style == .simple {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .white, location: 0.16),
                    .init(color: .white, location: 0.84),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        } else {
            Color.white
        }
    }
}

// MARK: - Queue panel

/// Presented by the player's list button: the queue plus the shuffle and
/// repeat controls (Musyonchez puts all three behind one button).
struct QueuePanel: View {
    @ObservedObject var engine: MusicEngine
    @Environment(\.dismiss) var dismiss

    var body: some View {
        ZStack {
            Color(red: 0.05, green: 0.05, blue: 0.07).ignoresSafeArea()

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Queue")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundColor(.white)
                    Spacer()
                    Button("Done") { dismiss() }
                        .font(.headline)
                        .foregroundColor(.appleMusicRed)
                }
                .padding(.top, 14)

                HStack(spacing: 10) {
                    modePill
                    Spacer()
                    Text("\(engine.queueTracks.count) songs")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.45))
                }

                if engine.queueTracks.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 30))
                            .foregroundColor(.white.opacity(0.4))
                        Text("Nothing in the queue")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.55))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 50)
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(engine.queueTracks.enumerated()), id: \.element.id) { idx, track in
                                AppleMusicTrackRow(track: track, isCurrent: idx == engine.queueCurrentIndex)
                                    .onTapGesture { engine.playFromQueue(at: idx) }
                                Divider().background(Color.white.opacity(0.1)).padding(.leading, 62)
                            }
                        }
                        .padding(.bottom, 30)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    /// Donor queue modes: icon segments joined by a hairline, lit when on.
    private var modePill: some View {
        Pill {
            PillSegment(
                symbol: "shuffle",
                highlighted: engine.shuffleMode == .songs,
                width: 52,
                label: engine.shuffleMode == .songs ? "Shuffle on" : "Shuffle off"
            ) { engine.toggleShuffle() }
            PillDivider()
            PillSegment(
                symbol: engine.repeatMode == .one ? "repeat.1" : "repeat",
                highlighted: engine.repeatMode != .none,
                width: 52,
                label: engine.repeatMode == .one
                    ? "Repeat one"
                    : (engine.repeatMode == .all ? "Repeat all" : "Repeat off")
            ) { engine.cycleRepeat() }
        }
    }
}
