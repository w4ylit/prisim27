import SwiftUI

/// The full player: artwork over the track's own palette, the technical
/// readout, a hairline scrubber, transport keys, and up-next. Pull it down
/// anywhere on the grab band, the handle or the artwork to close.
struct NowPlayingView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var player: LocalPlayer

    @State private var drag: CGFloat = 0
    @State private var scrubFraction: Double?

    /// What fills the artwork slot: lyrics, or the queue underneath.
    private enum Panel { case none, lyrics, upNext }
    @State private var panel: Panel = .none

    var body: some View {
        ZStack(alignment: .top) {
            background

            if let track = player.current {
                VStack(spacing: 0) {
                    grabBand
                    Spacer(minLength: 4)
                    if panel == .lyrics {
                        lyricsSlot
                            .frame(maxHeight: 292)
                    } else {
                        artwork(track)
                    }
                    Spacer(minLength: 8)
                    titles(track)
                        .padding(.top, 14)
                    scrubber
                        .padding(.top, 12)
                    transport
                        .padding(.top, 10)
                    footer
                        .padding(.top, 12)
                    if panel == .upNext {
                        upNext
                            .padding(.top, 10)
                    }
                    Spacer(minLength: 6)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
                .offset(y: drag)
            } else {
                VStack(spacing: 8) {
                    Text("Nothing Playing")
                        .font(Theme.title(17))
                        .foregroundColor(Theme.textSecondary)
                    Button("Close") { close() }
                        .font(Theme.detail(13))
                        .foregroundColor(Theme.accent)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .ignoresSafeArea(edges: .bottom)
    }

    // MARK: - Background

    private var background: some View {
        let colors = player.palette.count >= 2 ? player.palette : LocalPlayer.fallbackPalette
        return LinearGradient(
            colors: [
                colors[0].opacity(0.85),
                colors[1].opacity(0.95),
                Theme.background,
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .overlay(Color.black.opacity(0.28))
        .ignoresSafeArea()
    }

    // MARK: - Pieces

    private var grabBand: some View {
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .gesture(pullGesture)
            Capsule()
                .fill(Color.white.opacity(0.5))
                .frame(width: 38, height: 5)
                .padding(.top, 8)
                .frame(maxHeight: .infinity, alignment: .top)
                .gesture(pullGesture)
                .onTapGesture { close() }
                .accessibilityLabel("Close player")
        }
        .frame(height: 34)
    }

    private func artwork(_ track: Track) -> some View {
        ArtworkView(image: track.artwork, size: 196, radius: 14)
            .shadow(color: .black.opacity(0.45), radius: 22, y: 12)
            .scaleEffect(player.isPlaying ? 1 : 0.94)
            .animation(.spring(response: 0.4, dampingFraction: 0.75), value: player.isPlaying)
            .gesture(pullGesture)
    }

    private func titles(_ track: Track) -> some View {
        VStack(spacing: 3) {
            Text(track.title)
                .font(Theme.title(19))
                .foregroundColor(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(track.artistKey)
                .font(Theme.body(14))
                .foregroundColor(Theme.textSecondary)
                .lineLimit(1)
            Text(track.techLine.uppercased())
                .font(Theme.mono(9))
                .tracking(0.8)
                .foregroundColor(Theme.textTertiary)
                .lineLimit(1)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
    }

    private var scrubber: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                let fraction = scrubFraction ?? player.progress
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.22))
                        .frame(height: 3)
                    Capsule()
                        .fill(Theme.textPrimary)
                        .frame(width: max(0, width * fraction), height: 3)
                    Circle()
                        .fill(Theme.textPrimary)
                        .frame(width: 11, height: 11)
                        .offset(x: max(0, width * fraction) - 5.5)
                }
                .frame(height: 18)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let raw = value.location.x / width
                            scrubFraction = min(max(0, Double(raw)), 1)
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
            .font(Theme.mono(9))
            .foregroundColor(Theme.textTertiary)
        }
    }

    private var transport: some View {
        HStack(spacing: 22) {
            KeyButton(systemImage: "backward.fill", size: 46) { player.previous() }
                .accessibilityLabel("Previous")
            KeyButton(
                systemImage: player.isPlaying ? "pause.fill" : "play.fill",
                size: 64,
                filled: true
            ) {
                player.togglePlayPause()
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            KeyButton(systemImage: "forward.fill", size: 46) { player.next() }
                .accessibilityLabel("Next")
        }
        .frame(maxWidth: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            KeyButton(
                systemImage: "shuffle",
                size: 38
            ) {
                player.shuffle.toggle()
            }
            .overlay(
                Circle()
                    .strokeBorder(player.shuffle ? Theme.accent : Color.clear, lineWidth: 1.5)
            )
            .accessibilityLabel("Shuffle")

            KeyButton(systemImage: player.repeatMode.symbol, size: 38) {
                switch player.repeatMode {
                case .off: player.repeatMode = .all
                case .all: player.repeatMode = .one
                case .one: player.repeatMode = .off
                }
            }
            .accessibilityLabel("Repeat")

            Menu {
                ForEach(EqualizerPresets.all) { preset in
                    Button(preset.name) { player.equalizerPresetID = preset.id }
                }
            } label: {
                Text("EQ")
                    .font(Theme.micro(11))
                    .tracking(1)
                    .foregroundColor(Theme.textPrimary)
                    .frame(width: 38, height: 38)
                    .background(Theme.panelLift)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Theme.edgeStrong, lineWidth: 1))
            }
            .accessibilityLabel("Equalizer")

            Menu {
                if player.sleepTimerActive {
                    if let minutes = player.sleepRemainingMinutes {
                        Text("Stops in \(minutes) min")
                    } else {
                        Text("Stops at end of track")
                    }
                    Button("Cancel Sleep Timer", role: .destructive) {
                        player.clearSleepTimer()
                    }
                } else {
                    Button("15 Minutes") { player.setSleep(minutes: 15) }
                    Button("30 Minutes") { player.setSleep(minutes: 30) }
                    Button("45 Minutes") { player.setSleep(minutes: 45) }
                    Button("1 Hour") { player.setSleep(minutes: 60) }
                    Button("End of Track") { player.setSleepEndOfTrack() }
                }
            } label: {
                Image(systemName: player.sleepTimerActive ? "moon.zzz.fill" : "moon.zzz")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(player.sleepTimerActive ? Theme.accent : Theme.textPrimary)
                    .frame(width: 38, height: 38)
                    .background(Theme.panelLift)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Theme.edgeStrong, lineWidth: 1))
            }
            .accessibilityLabel("Sleep timer")

            Spacer()

            panelButton(
                title: "LYRICS",
                systemImage: "quote.bubble",
                active: panel == .lyrics
            ) {
                cycle(.lyrics)
            }

            panelButton(
                title: "UP NEXT",
                systemImage: "list.bullet",
                active: panel == .upNext
            ) {
                cycle(.upNext)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// The queue: tap a row to jump to it, tap × to drop it, Clear empties the rest.
    private var upNext: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("UP NEXT")
                    .font(Theme.micro(9))
                    .tracking(1)
                    .foregroundColor(Theme.textTertiary)
                Text(Fmt.count(player.upNext.count, "track"))
                    .font(Theme.mono(9))
                    .foregroundColor(Theme.textTertiary)
                Spacer()
                if !player.upNext.isEmpty {
                    Button("Clear") { player.clearUpNext() }
                        .font(Theme.micro(9))
                        .foregroundColor(Theme.accent)
                }
            }
            .padding(.horizontal, 2)

            if player.upNext.isEmpty {
                Text("Nothing queued")
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textTertiary)
                    .padding(.vertical, 4)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(Array(player.upNext.enumerated()), id: \.element.id) { offset, track in
                            let absolute = player.queueIndex + 1 + offset
                            HStack(spacing: 8) {
                                ArtworkView(image: track.artwork, size: 28, radius: 6)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(track.title)
                                        .font(Theme.title(13))
                                        .foregroundColor(Theme.textPrimary)
                                        .lineLimit(1)
                                    Text(track.format)
                                        .font(Theme.mono(9))
                                        .foregroundColor(Theme.textTertiary)
                                }
                                Spacer(minLength: 4)
                                Text(Fmt.time(track.duration))
                                    .font(Theme.mono(9))
                                    .foregroundColor(Theme.textTertiary)
                                Button(action: { player.removeFromQueue(at: absolute) }) {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundColor(Theme.textTertiary)
                                        .frame(width: 22, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove \(track.title) from the queue")
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                            .onTapGesture { player.jump(to: absolute) }
                        }
                    }
                }
                .frame(maxHeight: 96)
            }
        }
        .padding(10)
        .panel(radius: 12, fill: Theme.panel)
    }

    // MARK: - Panel pieces

    private func panelButton(
        title: String,
        systemImage: String,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(Theme.micro(9))
                    .tracking(0.8)
            }
            .foregroundColor(active ? Theme.accent : Theme.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .panel(radius: 9, fill: Theme.panel)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? [.isSelected] : [])
    }

    @ViewBuilder
    private var lyricsSlot: some View {
        if let document = player.lyrics, !document.lines.isEmpty {
            LyricsPanelView(
                document: document,
                focusIndex: player.focusLineIndex,
                onSeek: { time in player.seek(to: time) }
            )
        } else {
            VStack(spacing: 6) {
                Image(systemName: "quote.bubble")
                    .font(.system(size: 22))
                    .foregroundColor(Theme.textTertiary)
                Text("No lyrics for this track")
                    .font(Theme.title(14))
                    .foregroundColor(Theme.textSecondary)
                Text("Embedded lyrics or a .lrc file beside the audio are picked up automatically.")
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textTertiary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 12)
        }
    }

    private func cycle(_ target: Panel) {
        withAnimation(.easeInOut(duration: 0.22)) {
            panel = panel == target ? .none : target
        }
    }

    // MARK: - Pull to close

    private var pullGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard value.translation.height > 0,
                      abs(value.translation.height) > abs(value.translation.width)
                else { return }
                drag = value.translation.height
            }
            .onEnded { value in
                let travel = value.translation.height + value.predictedEndTranslation.height * 0.4
                if travel > 110 {
                    close()
                } else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) { drag = 0 }
                }
            }
    }

    private func close() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.92)) {
            app.showPlayer = false
            drag = 0
            panel = .none
        }
    }
}
