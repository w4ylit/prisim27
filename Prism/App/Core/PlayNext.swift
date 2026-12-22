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
    /// way a tap on the row does.
    func playNextOrStart(remote: RemoteTrack) {
        let placeholder = StreamCache.shared.placeholder(for: remote)
        if current == nil || queue.isEmpty {
            prepare(placeholder)
            play(placeholder, in: [placeholder])
        } else {
            playNext(placeholder)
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
