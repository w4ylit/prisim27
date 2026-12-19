import SwiftUI

/// Full-screen queue: everything in play order, the current track marked, tap
/// to jump, × to drop. Pushed from the player like the lyrics.
struct QueueScreen: View {
    @EnvironmentObject private var player: LocalPlayer

    var body: some View {
        List {
            if player.queue.isEmpty {
                Text("Nothing queued")
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textTertiary)
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(Array(player.queue.enumerated()), id: \.element.id) { index, track in
                        row(track: track, index: index)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 12))
                    }
                } header: {
                    Text(Fmt.count(player.queue.count, "track"))
                        .font(Theme.micro(9))
                        .tracking(1)
                        .foregroundColor(Theme.textTertiary)
                }
            }
        }
        .listStyle(.plain)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Queue")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Clear") { player.clearUpNext() }
                    .font(Theme.micro(11))
                    .foregroundColor(Theme.accent)
                    .disabled(player.upNext.isEmpty)
            }
        }
    }

    private func row(track: Track, index: Int) -> some View {
        let isCurrent = index == player.queueIndex
        return HStack(spacing: 10) {
            ArtworkView(image: track.artwork, size: 36, radius: 7)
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
            Spacer(minLength: 6)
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
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Theme.textTertiary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { player.jump(to: index) }
    }
}
