import SwiftUI

/// Long-press a song, Play next. One definition, so every list offers the same thing.
///
/// Play next puts the song straight after the one playing. With nothing playing there is no
/// "after", so the song simply starts — the same as tapping it.
extension LocalPlayer {
    func playNextOrStart(_ track: Track) {
        if current == nil || queue.isEmpty {
            play(track, in: [track])
        } else {
            playNext(track)
        }
    }

    /// A YouTube Music song: the placeholder stands in until the engine resolves it, the same
    /// way a tap on the row does. With nothing playing, the song starts with its radio, as a tap does.
    @MainActor
    func playNextOrStart(remote: RemoteTrack) {
        if current == nil || queue.isEmpty {
            prepare(StreamCache.shared.placeholder(for: remote))
            Task { await RemoteAutoplay.shared.begin(remote, player: self) }
        } else {
            playNext(RemoteAutoplay.shared.register(remote))
        }
    }

    /// Add to queue: at the end of what is playing. With nothing playing, the song starts.
    @MainActor
    func addToQueueOrStart(remote: RemoteTrack) {
        if current == nil || queue.isEmpty {
            playNextOrStart(remote: remote)
        } else {
            enqueue([RemoteAutoplay.shared.register(remote)])
        }
    }

    /// Add to queue for a song already on this phone.
    func addToQueueOrStart(_ track: Track) {
        if current == nil || queue.isEmpty {
            play(track, in: [track])
        } else {
            enqueue([track])
        }
    }
}

extension View {
    /// A long-press menu with Play next, for a row that has no menu of its own.
    func playNextMenu(_ action: @escaping () -> Void) -> some View {
        contextMenu {
            Button(action: action) {
                Label("Play next", systemImage: "arrow.turn.down.right")
            }
        }
    }
}
