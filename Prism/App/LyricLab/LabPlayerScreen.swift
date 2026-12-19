import SwiftUI

/// The lab's player screen: the app's BitChord-style player layout — artwork
/// high and centred, the titles under it, a hairline scrubber, the transport
/// row with the play key flanked by shuffle and repeat, and a bottom row of
/// small keys — all driven by the silent `LabPlayer` transport. The full
/// player UI can be exercised on a real device (320pt screens included) with
/// no audio engine attached; lyrics, the queue and the stamp editor push just
/// as they do in the shipping player.
struct LabPlayerScreen: View {
    @ObservedObject var player: LabPlayer
    @ObservedObject var document: LyricLabDocument

    @State private var scrubFraction: Double?

    var body: some View {
        ZStack {
            LabBackground()
            if let track = player.current {
                VStack(spacing: 0) {
                    artwork(track)
                    titles(track)
                        .padding(.top, 12)
                    scrubber
                        .padding(.top, 16)
                    transport
                        .padding(.top, 6)
                    keys
                        .padding(.top, 12)
                    Spacer(minLength: 6)
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 8)
            } else {
                EmptyNote(icon: "music.note", title: "Nothing Playing", message: "The lab queue is empty.")
            }
        }
        .navigationTitle("Lab Player")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Pieces

    private func artwork(_ track: Track) -> some View {
        ArtworkView(image: track.artwork, size: 208, radius: 12)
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
    }

    /// Hairline scrubber with a small thumb — the same recipe as the shipping
    /// player, against the lab transport.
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
            .frame(height: 16)

            HStack {
                Text(Fmt.time(scrubFraction.map { $0 * player.duration } ?? player.currentTime))
                Spacer()
                Text("-" + Fmt.time(max(0, player.duration - (scrubFraction.map { $0 * player.duration } ?? player.currentTime))))
            }
            .font(Theme.mono(9))
            .foregroundColor(Theme.textTertiary)
        }
    }

    /// The transport row: shuffle and repeat flanking the keys, the play key
    /// the only large control — BitChord's arrangement.
    private var transport: some View {
        HStack(spacing: 0) {
            smallKey("shuffle", active: player.shuffle) {
                player.shuffle.toggle()
            }
            .frame(maxWidth: .infinity)

            KeyButton(systemImage: "backward.fill", size: 40) { player.previous() }
                .frame(maxWidth: .infinity)

            KeyButton(
                systemImage: player.isPlaying ? "pause.fill" : "play.fill",
                size: 58,
                filled: true
            ) { player.togglePlayPause() }
            .frame(maxWidth: .infinity)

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

    /// The bottom key row: lyrics, the queue, the rate dial, the stamp editor —
    /// the lab's stand-ins for the EQ and sleep keys. Everything pushes, like
    /// the shipping player.
    private var keys: some View {
        HStack(spacing: 0) {
            NavigationLink(destination: LabLyricsView(player: player, document: document)) {
                keyLabel("quote.bubble", active: document.isSynced)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)

            NavigationLink(destination: LabQueueScreen(player: player)) {
                keyLabel("list.bullet", active: player.queue.count > 1)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)

            rateKey
                .frame(maxWidth: .infinity)

            NavigationLink(destination: LabStampEditor(player: player, document: document)) {
                keyLabel("square.and.pencil", active: false)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    /// The rate dial on a small key: 1× → ½× → ¼× → 1×.
    private var rateKey: some View {
        Button(action: { player.cycleRate() }) {
            Text(player.rateLabel)
                .font(Theme.mono(11))
                .foregroundColor(player.rate != 1 ? Theme.accent : Theme.textSecondary)
                .frame(width: 40, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
}

/// The lab's queue: the three fixture tracks, tap to jump — the same row the
/// real queue screen renders, so queue behaviour is visible too. Fixtures
/// are honestly labelled.
struct LabQueueScreen: View {
    @ObservedObject var player: LabPlayer

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 0) {
                ForEach(Array(player.queue.enumerated()), id: \.element.url) { index, track in
                    Button {
                        player.jump(to: index)
                    } label: {
                        TrackRow(track: track, isCurrent: index == player.queueIndex)
                    }
                    .buttonStyle(.plain)

                    if index < player.queue.count - 1 {
                        Divider().background(Theme.edge)
                    }
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 10)

            Text("Lab fixtures — synthetic tracks, no audio. The transport is a silent clock.")
                .font(Theme.mono(10))
                .foregroundColor(Theme.textTertiary)
                .padding(.bottom, 12)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Lab Queue")
        .navigationBarTitleDisplayMode(.inline)
    }
}
