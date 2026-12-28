import SwiftUI

/// The motion of the player's open, close and snap-back. The numbers are BitChord's
/// `PlayerDockMotion` (BitChord-iOS, GPL-3.0), which are Android 1.8's.
///
/// BitChord's dock is a critically damped spring. A SwiftUI interpolating spring with the same
/// stiffness and damping = 2·√stiffness is that same spring, so a flick carries the same way.
enum DockMotion {
    /// BitChord's `PlayerDockMotion.stiffness`.
    static let stiffness: Double = 195

    /// Opening and closing the player: critically damped at stiffness 195.
    static let spring = Animation.interpolatingSpring(
        mass: 1,
        stiffness: stiffness,
        damping: 2 * stiffness.squareRoot()
    )

    /// Snap-back after a release that did not reach the close threshold (BitChord's `liftSpringBack`).
    static let snapBack = Animation.interpolatingSpring(mass: 1, stiffness: 400, damping: 26)

    /// The dim over the app behind the open player (BitChord's `scrimAlpha`).
    static let scrimAlpha: Double = 0.32

    /// Under Reduce Motion the travel is a short ease, never a spring.
    static let reducedEase = Animation.easeInOut(duration: 0.2)

    static func opening(reduced: Bool) -> Animation {
        reduced ? reducedEase : spring
    }
}
