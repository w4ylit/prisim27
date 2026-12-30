//
//  iOS15Compat.swift
//  SwiftyTube
//
//  Stand-ins for the standard-library types this package was written against, which need iOS 16+.
//  Prism's floor is iOS 15, and a module-level type shadows the stdlib one inside this module only,
//  so the rest of the code reads the same. Public API does not use these types.
//

import Foundation

/// A span of time, in nanoseconds. Mirrors the parts of `Swift.Duration` this package uses. Public
/// because `RetryPolicy` exposes it; the stdlib type is iOS 16+.
public struct Duration: Comparable, Hashable, Sendable {
    public let nanoseconds: Int64

    public init(nanoseconds: Int64) {
        self.nanoseconds = nanoseconds
    }

    public static func seconds(_ value: Int) -> Duration {
        Duration(nanoseconds: Int64(value) * 1_000_000_000)
    }

    public static func seconds(_ value: Double) -> Duration {
        Duration(nanoseconds: Int64(value * 1_000_000_000))
    }

    public static func milliseconds(_ value: Int) -> Duration {
        Duration(nanoseconds: Int64(value) * 1_000_000)
    }

    /// The Sabr code keeps its intervals as Int64 milliseconds. Without this overload the call
    /// falls back to the stdlib's iOS 16 `Duration`, which is what the build reported.
    public static func milliseconds(_ value: Int64) -> Duration {
        Duration(nanoseconds: value * 1_000_000)
    }

    public static func < (lhs: Duration, rhs: Duration) -> Bool { lhs.nanoseconds < rhs.nanoseconds }

    public static func + (lhs: Duration, rhs: Duration) -> Duration {
        Duration(nanoseconds: lhs.nanoseconds + rhs.nanoseconds)
    }

    public static func += (lhs: inout Duration, rhs: Duration) {
        lhs = lhs + rhs
    }

    public static func * (lhs: Duration, rhs: Double) -> Duration {
        Duration(nanoseconds: Int64(Double(lhs.nanoseconds) * rhs))
    }

    /// Whole seconds and the remainder in attoseconds, as `Swift.Duration.components` gives them.
    public var components: (seconds: Int64, attoseconds: Int64) {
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

        func duration(to other: Instant) -> Duration { other - self }

        /// `Instant.advanced(by:)` from the stdlib, which is iOS 16+.
        func advanced(by duration: Duration) -> Instant { self + duration }

        static func + (lhs: Instant, rhs: Duration) -> Instant {
            Instant(nanos: UInt64(max(0, Int64(lhs.nanos) + rhs.nanoseconds)))
        }
    }

    static var now: Instant {
        Instant(nanos: DispatchTime.now().uptimeNanoseconds)
    }
}

extension Task where Success == Never, Failure == Never {
    /// `Task.sleep(for:)` from iOS 16, on the nanosecond form iOS 15 has.
    static func sleep(for duration: Duration) async throws {
        try await Task<Never, Never>.sleep(nanoseconds: UInt64(max(0, duration.nanoseconds)))
    }
}

/// `OSAllocatedUnfairLock` from iOS 16, on an `NSLock`, with the same `withLock` shape.
final class OSAllocatedUnfairLock<State>: @unchecked Sendable {
    private let lock = NSLock()
    private var state: State

    init(initialState: State) {
        state = initialState
    }

    func withLock<R>(_ body: (inout State) throws -> R) rethrows -> R {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }
}
