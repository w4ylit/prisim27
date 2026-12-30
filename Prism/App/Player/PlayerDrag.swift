import Combine
import SwiftUI

/// How far the open player is pulled down by a drag on its grab strip: 0 in place, 1 gone.
/// The scrim behind the player reads it, so the dim fades out as the player leaves.
final class PlayerDrag: ObservableObject {
    static let shared = PlayerDrag()
    @Published var progress: CGFloat = 0
    private init() {}
}

/// The dim layer behind the open player (`DockMotion.scrimAlpha`, 32% black). It is drawn by the shell,
/// under the player. It fades in when the player opens and out when it closes, and while the player is
/// dragged down it fades with the drag.
struct PlayerScrim: View {
    let open: Bool
    @ObservedObject private var drag = PlayerDrag.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Color.black
            .opacity(open ? DockMotion.scrimAlpha * (1 - Double(drag.progress)) : 0)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .animation(DockMotion.opening(reduced: reduceMotion), value: open)
    }
}
