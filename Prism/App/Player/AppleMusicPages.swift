import SwiftUI
import Perception

// The lyrics and queue pages for the Apple Music player. They use the same panels as the Classic and
// Full screen players (BitChord's lyrics host, or Prism's lyrics panel for the other styles) and the
// same `LocalPlayer` calls for the queue. The queue rows are built here because the Classic queue's
// rows are private to `NowPlayingView.swift`.

/// The lyrics page: the lyrics style the user picked, or a plain message when there are no lyrics.
struct AppleMusicLyricsPage: View {
    @Environment(\.playerInk) private var ink
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var lyricsPrefs = LyricsPrefs.shared
    @State private var optionsOpen = false

    var body: some View {
        WithPerceptionTracking {
            Group {
            if let document = player.lyrics, !document.lines.isEmpty {
                if lyricsPrefs.style == .bitchord {
                    BitChordLyricsHost(
                        document: document,
                        trackKey: player.current.map { "\($0.id)" } ?? "",
                        player: player,
                        onSeek: { player.seek(to: $0) }
                    )
                } else {
                    LyricsPanelView(
                        document: document,
                        focusIndex: player.focusLineIndex,
                        tint: player.palette.first ?? Theme.accent,
                        onSeek: { player.seek(to: $0) },
                        optionsOpen: $optionsOpen
                    )
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 24))
                        .foregroundColor(ink.tertiary)
                    Text("No lyrics for this track")
                        .font(Theme.title(15))
                        .foregroundColor(ink.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            }
        }
    }
}

/// The queue page: what was played, what is playing, and what is next. Tap a song to play it; swipe
/// an upcoming song to remove it. Opens on the song that is playing.
struct AppleMusicQueuePage: View {
    @Environment(\.playerInk) private var ink
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared

    var body: some View {
        WithPerceptionTracking {
            ScrollViewReader { proxy in
                List {
                    ClearAppleMusicListBackground()
                        .frame(height: 0)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)

                    let now = player.queueIndex
                    let played = Array(player.queue.indices.prefix(max(0, now)))
                    let upcoming = player.queue.indices.filter { $0 > now }

                    if !played.isEmpty {
                        queueHeading("Previously played")
                        ForEach(played, id: \.self) { index in
                            queueRow(index)
                        }
                    }
                    if player.queue.indices.contains(now) {
                        queueHeading("Now playing")
                        queueRow(now)
                    }
                    if !upcoming.isEmpty {
                        queueHeading("Next in queue")
                        ForEach(upcoming, id: \.self) { index in
                            queueRow(index)
                        }
                    }
                }
                .listStyle(.plain)
                .environment(\.colorScheme, .dark)
                .onAppear {
                    player.resolveMissingAlbums()
                    let now = player.queueIndex
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        guard player.queue.indices.contains(now) else { return }
                        proxy.scrollTo(now, anchor: .center)
                    }
                }
                .onChange(of: player.queue.count) { _ in
                    player.resolveMissingAlbums()
                }
            }
        }
    }

    private func queueHeading(_ title: String) -> some View {
        Text(title)
            .letterSpacing(1.0)
            .font(Theme.micro(10))
            .textCase(.uppercase)
            .foregroundColor(ink.tertiary)
            .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    @ViewBuilder
    private func queueRow(_ index: Int) -> some View {
        if player.queue.indices.contains(index) {
            let track = player.queue[index]
            let isCurrent = index == player.queueIndex
            let isUpcoming = index > player.queueIndex
            HStack(spacing: 10) {
                ArtworkView(image: track.artwork, size: 42, radius: 7)
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title)
                        .font(Theme.title(14))
                        .foregroundColor(isCurrent ? Theme.accent : ink.primary)
                        .lineLimit(1)
                    Text(track.artistKey)
                        .font(Theme.body(11))
                        .foregroundColor(ink.tertiary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if isCurrent {
                    Image(systemName: "waveform")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.accent)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { player.jump(to: index) }
            .swipeActions(edge: .trailing) {
                if isUpcoming {
                    Button(role: .destructive) {
                        withAnimation(Motion.quick) { player.removeFromQueue(at: index) }
                    } label: {
                        Label("Remove", systemImage: "trash")
                    }
                }
            }
            .id(index)
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }
}

/// Makes the List it sits in transparent. iOS 15 has no `scrollContentBackground`, so the table's own
/// background is cleared once the table exists. Copied from the Classic queue's helper, which is private.
private struct ClearAppleMusicListBackground: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async {
            var node: UIView? = uiView
            while let current = node {
                if let table = current as? UITableView {
                    table.backgroundColor = .clear
                    table.backgroundView = nil
                    return
                }
                node = current.superview
            }
        }
    }
}
