import Foundation

/// iOS 15 stand-in for the stdlib `Duration` (available from iOS 16), which the
/// vendored BitChord modules use for sleep timers and autoplay delays.
struct CompatDuration: Comparable, Hashable {
    var nanos: Int64

    static func seconds(_ value: Int) -> CompatDuration {
        CompatDuration(nanos: Int64(value) * 1_000_000_000)
    }

    static func seconds(_ value: Double) -> CompatDuration {
        CompatDuration(nanos: Int64(value * 1_000_000_000))
    }

    static func milliseconds(_ value: Int) -> CompatDuration {
        CompatDuration(nanos: Int64(value) * 1_000_000)
    }

    static func minutes(_ value: Int) -> CompatDuration {
        CompatDuration(nanos: Int64(value) * 60 * 1_000_000_000)
    }

    var secondsValue: Double { Double(nanos) / 1_000_000_000 }

    static func < (lhs: CompatDuration, rhs: CompatDuration) -> Bool { lhs.nanos < rhs.nanos }
    static func + (lhs: CompatDuration, rhs: CompatDuration) -> CompatDuration {
        CompatDuration(nanos: lhs.nanos + rhs.nanos)
    }
    static func - (lhs: CompatDuration, rhs: CompatDuration) -> CompatDuration {
        CompatDuration(nanos: lhs.nanos - rhs.nanos)
    }
    static func * (lhs: CompatDuration, rhs: Double) -> CompatDuration {
        CompatDuration(nanos: Int64(Double(lhs.nanos) * rhs))
    }
}

extension CompatDuration {
    /// Mirrors the stdlib `Duration.components` shape the donor reads:
    /// `seconds` plus `attoseconds` (1 ns = 1e9 attoseconds).
    var components: (seconds: Int64, attoseconds: Int64) {
        let seconds = nanos / 1_000_000_000
        let remainder = nanos % 1_000_000_000
        return (seconds, remainder * 1_000_000_000)
    }
}

/// iOS 15 stand-in for `ContinuousClock`: a monotonic clock that keeps
/// counting while the device sleeps, which is what the donor sleep timer
/// relies on (`DispatchTime` is mach_absolute_time based, so it does too).
enum CompatClock {
    struct Instant: Comparable {
        let uptimeNanos: UInt64
        static func < (lhs: Instant, rhs: Instant) -> Bool { lhs.uptimeNanos < rhs.uptimeNanos }
    }

    static var now: Instant { Instant(uptimeNanos: DispatchTime.now().uptimeNanoseconds) }

    static func duration(from start: Instant, to end: Instant) -> CompatDuration {
        let delta = end.uptimeNanos >= start.uptimeNanos ? end.uptimeNanos - start.uptimeNanos : 0
        return CompatDuration(nanos: Int64(delta))
    }

    /// `ContinuousClock.now - start` in the donor sources.
    static func elapsed(since start: Instant) -> CompatDuration {
        duration(from: start, to: now)
    }
}

extension Task where Success == Never, Failure == Never {
    /// `Task.sleep(for:)` is iOS 16+; this is the iOS 15 spelling.
    static func sleep(compat duration: CompatDuration) async throws {
        try await Task.sleep(nanoseconds: UInt64(max(0, duration.nanos)))
    }
}
