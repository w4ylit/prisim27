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

    static let zero = Duration(nanoseconds: 0)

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

        static func - (lhs: Instant, rhs: Duration) -> Instant {
            Instant(nanos: UInt64(max(0, Int64(lhs.nanos) - rhs.nanoseconds)))
        }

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

/// Regex literals (`#/.../#`, `wholeMatch`, `firstMatch(of:)`) from iOS 16, on `NSRegularExpression`.
/// The patterns keep the syntax the literals used.
struct TextMatch {
    let range: Range<String.Index>
    /// `groups[0]` is the whole match; `groups[1...]` are the captures, `""` when a group did not match.
    let groups: [String]
}

enum TextPattern {
    /// The first match of `pattern` in `text`.
    static func firstMatch(_ pattern: String, in text: String) -> TextMatch? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let whole = NSRange(location: 0, length: (text as NSString).length)
        guard let match = regex.firstMatch(in: text, range: whole) else { return nil }
        return textMatch(match, in: text)
    }

    /// Whether the whole of `text` matches `pattern`.
    static func isWhole(_ pattern: String, in text: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: "\\A(?:" + pattern + ")\\z") else { return false }
        let whole = NSRange(location: 0, length: (text as NSString).length)
        return regex.firstMatch(in: text, range: whole) != nil
    }

    private static func textMatch(_ match: NSTextCheckingResult, in text: String) -> TextMatch? {
        guard let range = Range(match.range, in: text) else { return nil }
        let ns = text as NSString
        var groups: [String] = []
        for index in 0..<match.numberOfRanges {
            let part = match.range(at: index)
            groups.append(part.location == NSNotFound ? "" : ns.substring(with: part))
        }
        return TextMatch(range: range, groups: groups)
    }
}
