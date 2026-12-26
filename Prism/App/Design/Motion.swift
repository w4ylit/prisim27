import SwiftUI

/// The motion the app uses for a change on screen. Springs, not timed curves: a spring carries on
/// through its target a little and settles, which is how the system's own transitions move.
enum Motion {
    /// The default: a panel opening, a list filling in, a fade.
    static let standard = Animation.spring(response: 0.35, dampingFraction: 0.85)
    /// Small things: a chip, a toggle, a caption.
    static let quick = Animation.spring(response: 0.25, dampingFraction: 0.9)
    /// Larger changes: a page or a slide, moving across most of the screen.
    static let gentle = Animation.spring(response: 0.5, dampingFraction: 0.82)
}
