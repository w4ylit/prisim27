import Foundation

/// How often the elapsed time is allowed to reach the interface.
///
/// `LocalPlayer` ticks five times a second, and every publish of `currentTime`
/// invalidates every view observing the player — cover, panel, lyrics, scrubbers, the
/// mini dock — whether or not any of them shows time. That is the frame cost the owner
/// feels as "less than 60fps".
///
/// The clock therefore throttles *publication* rather than accuracy: the player still
/// integrates time every 0.2s, but the value reaches the views at 20 Hz while the player
/// is open, and at 2 Hz while only the mini dock is on screen — where the progress bar
/// moves one point every few seconds and nothing else reads the time at all.
enum PlaybackClock {
    /// Set by the shell: true while the full player is on screen.
    static var fullPlayerVisible = false

    /// The minimum gap between published times.
    static var publishInterval: TimeInterval {
        fullPlayerVisible ? 0.05 : 0.5
    }

    /// True when a tick's time is different enough to be worth a redraw.
    static func shouldPublish(previous: TimeInterval, next: TimeInterval) -> Bool {
        next < previous || next - previous >= publishInterval || next >= 1e9
    }
}
