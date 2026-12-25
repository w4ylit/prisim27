//
//  iOS15Compat.swift (SwiftyJS copy; internal, as the package does not expose Duration)
//  SwiftyJS
//
//  Stand-ins for the standard-library types this package was written against, which need iOS 16+.
//  Prism's floor is iOS 15, and a module-level type shadows the stdlib one inside this module only,
//  so the rest of the code reads the same. Public API does not use these types.
//

import Foundation

/// A span of time, in nanoseconds. Mirrors the parts of `Swift.Duration` this package uses. Public
/// because `RetryPolicy` exposes it; the stdlib type is iOS 16+.
struct Duration: Comparable, Hashable, Sendable {
    let nanoseconds: Int64

    init(nanoseconds: Int64) {
        self.nanoseconds = nanoseconds
    }

    static func seconds(_ value: Int) -> Duration {
        Duration(nanoseconds: Int64(value) * 1_000_000_000)
    }

    static func seconds(_ value: Double) -> Duration {
        Duration(nanoseconds: Int64(value * 1_000_000_000))
    }

    static func milliseconds(_ value: Int) -> Duration {
        Duration(nanoseconds: Int64(value) * 1_000_000)
    }

    static func < (lhs: Duration, rhs: Duration) -> Bool { lhs.nanoseconds < rhs.nanoseconds }

    static func + (lhs: Duration, rhs: Duration) -> Duration {
        Duration(nanoseconds: lhs.nanoseconds + rhs.nanoseconds)
    }

    static func += (lhs: inout Duration, rhs: Duration) {
        lhs = lhs + rhs
    }

    static func * (lhs: Duration, rhs: Double) -> Duration {
        Duration(nanoseconds: Int64(Double(lhs.nanoseconds) * rhs))
    }

    /// Whole seconds and the remainder in attoseconds, as `Swift.Duration.components` gives them.
    var components: (seconds: Int64, attoseconds: Int64) {
        let seconds = nanoseconds / 1_000_000_000
        let remainder = nanoseconds % 1_000_000_000
        return (seconds, remainder * 1_000_000_000)
    }
}

/// A monotonic clock, as `ContinuousClock` is. Reads the system's uptime, which does not move
/// when the wall clock changes.
struct ContinuousClock {
    struct Instant: Comparable, Hashable, Sendable {
        fileprivate let nanos: UInt64

        /// Lets `.now` read as it does on `ContinuousClock.Instant`.
        static var now: Instant { ContinuousClock.now }

        static func < (lhs: Instant, rhs: Instant) -> Bool { lhs.nanos < rhs.nanos }

        static func - (lhs: Instant, rhs: Instant) -> Duration {
            Duration(nanoseconds: Int64(lhs.nanos) - Int64(rhs.nanos))
        }

        static func + (lhs: Instant, rhs: Duration) -> Instant {
            Instant(nanos: UInt64(max(0, Int64(lhs.nanos) + rhs.nanoseconds)))
        }
    }

    static var now: Instant {
        Instant(nanos: DispatchTime.now().uptimeNanoseconds)
    }
}
