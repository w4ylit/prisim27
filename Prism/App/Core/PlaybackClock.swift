import Foundation
import Combine
import SwiftUI
import Perception

/// The clock the interface renders from, separate from the player's state.
///
/// `LocalPlayer` runs at five ticks a second to keep audio position honest, and every
/// `@Published` change on it invalidates every view observing it: cover, panel, lyrics,
/// scrubbers, mini dock. Time does not belong in that set — a cover does not change
/// when a second passes.
///
/// So time moved out. The player integrates position silently, and this object publishes
/// a bare tick at the rate the *display* needs. Views that show time read `tick`; views
/// that show artwork never hear about it.
final class PlaybackClock: ObservableObject {
    static let shared = PlaybackClock()

    /// Incremented at the display rate while playing. Read it to depend on time.
    @Published private(set) var tick: UInt64 = 0

    private var timer: Timer?
    private var interval: TimeInterval = 1.0 / 20.0

    private init() {}

    /// Called when playback starts. `interval` is the redraw rate for time-dependent
    /// views: 20 Hz open, 2 Hz for a progress bar nobody is touching.
    func start(interval: TimeInterval) {
        guard timer == nil || abs(self.interval - interval) > 0.001 else { return }
        stop()
        self.interval = interval
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.tick &+= 1
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick &+= 1
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}

/// Redraw signal for the player's state: the track, the queue, play or pause, the palette and the
/// lyrics. Build 404 made `LocalPlayer` `@Observable`, which stopped these changes from redrawing the
/// views that show them (the play icon, the queue after a delete). `LocalPlayer` bumps this on each
/// change, and every view that reads the player observes it. It does not tick: time stays on
/// `PlaybackClock`, so the views that only show state do not redraw five times a second.
final class PlayerSignal: ObservableObject {
    static let shared = PlayerSignal()

    @Published private(set) var revision: UInt64 = 0

    private init() {}

    func bump() {
        revision &+= 1
    }
}

/// A progress bar that redraws from the clock, so the player's own state need not
/// publish five times a second for one two-point-high line.
struct ClockProgress: View {
    let tint: Color
    @ObservedObject private var clock = PlaybackClock.shared
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared

    var body: some View {
        WithPerceptionTracking {
            let progress = player.progress
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Theme.hairline
                    tint.frame(width: max(0, geo.size.width * progress))
                }
            }
            .frame(height: 2)
            .clipShape(Capsule())
            // No `.id` here: an identity that changes with every tick rebuilt the bar on every tick.
            // The bar redraws from `clock` on its own.
    
        }
    }
}
