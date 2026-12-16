import SwiftUI
import MediaPlayer

// MARK: - Full-screen player

/// The expanded player: a full-page (not sheet) surface with an
/// Apple-Music-style drag handle instead of a chevron, Musyonchez-style
/// lean transport controls and bottom action bar, and per-feature styles
/// driven by Settings. Sized to fit a 4-inch (iPhone SE) screen first.
struct FullNowPlayingView: View {
    @ObservedObject var engine: MusicEngine
    @Environment(\.dismiss) var dismiss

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
                    average: engine.nowPlayingAverageColor,
                    dimmed: showLyrics
                )
                .ignoresSafeArea()

                if let track = engine.currentTrack {
                    VStack(spacing: 0) {
                        dragHandleBar
                        if showLyrics {
                            LyricsListView(engine: engine, style: lyricsStyle)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            playerBody(track: track, geo: geo)
                        }
                        actionsRow
                    }
                    .padding(.horizontal, 20)
                    .frame(width: geo.size.width, height: geo.size.height)
                    // Follows the finger while dragging the handle down.
                    .offset(y: dragOffset)
                } else {
                    // The system queue was cleared while the player was open.
                    VStack {
                        Spacer()
                        Text("Nothing Playing")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.6))
                        Spacer()
                    }
                }
            }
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

    // MARK: - Drag handle (the "apple style bar": tap or swipe down to close)

    private var dragHandleBar: some View {
        Capsule()
            .fill(Color.white.opacity(0.4))
            .frame(width: 40, height: 5)
            .padding(.top, 10)
            .padding(.bottom, 4)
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

    // MARK: - Artwork / transport (compact 4-inch rhythm)

    private func playerBody(track: TrackItem, geo: GeometryProxy) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 4)

            HStack {
                Spacer()
                ArtView(track: track, size: min(geo.size.width - 80, geo.size.height * 0.42), radius: 16)
                    .scaleEffect(engine.isPlaying ? 1.0 : 0.9)
                    .animation(.spring(response: 0.45, dampingFraction: 0.75), value: engine.isPlaying)
                    .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
                Spacer()
            }

            // The leftover height lands here, lifting the controls cluster
            // (and the action buttons) off the bottom edge on small screens.
            Spacer(minLength: 8)

            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(track.artist)
                    .font(.system(size: 15))
                    .foregroundColor(.white.opacity(0.65))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 12)

            scrubber(track: track)

            controls
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func scrubber(track: TrackItem) -> some View {
        VStack(spacing: 4) {
            // While scrubbing, the slider shows the drag value instead of
            // fighting the 4 Hz timer updates.
            Slider(
                value: Binding(
                    get: { isScrubbing ? scrubValue : engine.currentTime },
                    set: { scrubValue = $0 }
                ),
                in: 0...max(track.duration, 1),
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
            .tint(.white)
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
        HStack(spacing: 54) {
            Button(action: { engine.previousTrack() }) {
                Image(systemName: "backward.fill")
                    .font(.system(size: 30))
                    .foregroundColor(.white)
            }
            .accessibilityLabel("Previous track")

            Button(action: { engine.togglePlayPause() }) {
                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 50))
                    .foregroundColor(.white)
            }
            .accessibilityLabel(engine.isPlaying ? "Pause" : "Play")

            Button(action: { engine.nextTrack() }) {
                Image(systemName: "forward.fill")
                    .font(.system(size: 30))
                    .foregroundColor(.white)
            }
            .accessibilityLabel("Next track")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    // MARK: - Bottom action bar (lyrics · sleep · queue)

    /// Evenly distributed action bar sitting right under the controls —
    /// raised off the bottom edge (Musyonchez puts moon + list here).
    private var actionsRow: some View {
        HStack(spacing: 0) {
            lyricsButton
                .frame(maxWidth: .infinity)
            sleepTimerButton
                .frame(maxWidth: .infinity)
            queueButton
                .frame(maxWidth: .infinity)
        }
        .padding(.top, 12)
        .padding(.bottom, 16)
    }

    private var lyricsButton: some View {
        Button(action: { withAnimation(.easeInOut(duration: 0.25)) { showLyrics.toggle() } }) {
            Image(systemName: "quote.bubble.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(showLyrics ? .black : .white)
                .frame(width: 42, height: 42)
                .background(showLyrics ? Color.white : Color.white.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .accessibilityLabel(showLyrics ? "Hide lyrics" : "Show lyrics")
    }

    private var sleepTimerButton: some View {
        Menu {
            if let end = engine.sleepTimerEndsAt {
                Text("Stops in \(remainingMinutes(until: end))")
                Button("Cancel Timer", role: .destructive) { engine.clearSleepTimer() }
            } else if engine.sleepEndOfTrack {
                Text("Stops at end of track")
                Button("Cancel Timer", role: .destructive) { engine.clearSleepTimer() }
            } else {
                Button("15 Minutes") { engine.setSleepTimer(minutes: 15) }
                Button("30 Minutes") { engine.setSleepTimer(minutes: 30) }
                Button("45 Minutes") { engine.setSleepTimer(minutes: 45) }
                Button("1 Hour") { engine.setSleepTimer(minutes: 60) }
                Button("End of Track") { engine.setSleepEndOfTrack(true) }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: engine.isSleepTimerActive ? "moon.fill" : "moon")
                    .font(.system(size: 16, weight: .medium))
                if let end = engine.sleepTimerEndsAt {
                    Text(remainingMinutes(until: end))
                        .font(.system(size: 11, weight: .semibold))
                }
            }
            .foregroundColor(engine.isSleepTimerActive ? .appleMusicRed : .white)
            .frame(minWidth: 42, minHeight: 42)
            .background(Color.white.opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .accessibilityLabel("Sleep timer")
    }

    private var queueButton: some View {
        Button(action: { showQueue = true }) {
            Image(systemName: "list.bullet")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 42, height: 42)
                .background(Color.white.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .accessibilityLabel("Queue")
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

// MARK: - Lyrics list (YT Music look, both styles)

/// Left-aligned, uniformly bold lines: the active line is painted white,
/// the rest stay dimmed — no size changes as lines advance (the look the
/// user picked from YouTube Music on iPhone SE). `.apple` is the roomier
/// type scale; `.mornye` is the denser list.
struct LyricsListView: View {
    @ObservedObject var engine: MusicEngine
    let style: LyricsDisplayStyle

    private var fontSize: CGFloat { style == .apple ? 23 : 19 }
    private var lineSpacing: CGFloat { style == .apple ? 18 : 13 }

    var body: some View {
        ScrollViewReader { proxy in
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
                        ForEach(Array(engine.syncedLyrics.enumerated()), id: \.element.id) { idx, line in
                            let active = engine.activeLyricIndex == idx
                            Text(line.text)
                                .font(.system(size: fontSize, weight: .bold))
                                .foregroundColor(active ? .white : .white.opacity(style == .apple ? 0.4 : 0.45))
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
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
            .onChange(of: engine.activeLyricIndex) { target in
                if let t = target {
                    withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(t, anchor: .center) }
                }
            }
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
                    shuffleChip
                    repeatChip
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

    private var shuffleChip: some View {
        Button(action: { engine.toggleShuffle() }) {
            Label("Shuffle", systemImage: "shuffle")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(engine.shuffleMode == .songs ? .appleMusicRed : .white.opacity(0.75))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.1))
                .clipShape(Capsule())
        }
        .accessibilityLabel("Shuffle")
    }

    private var repeatChip: some View {
        Button(action: { engine.cycleRepeat() }) {
            Label(
                engine.repeatMode == .one ? "Repeat One" : "Repeat",
                systemImage: engine.repeatMode == .one ? "repeat.1" : "repeat"
            )
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(engine.repeatMode != .none ? .appleMusicRed : .white.opacity(0.75))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.1))
            .clipShape(Capsule())
        }
        .accessibilityLabel("Repeat")
    }
}
