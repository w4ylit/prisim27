import Foundation

/// `NSLocking.withLock` is iOS 16+; the donor guards nearly every shared
/// counter with it (86 call sites), so it gets the obvious iOS 15 body.
extension NSLocking {
    @discardableResult
    func withLock<Result>(_ body: () throws -> Result) rethrows -> Result {
        lock()
        defer { unlock() }
        return try body()
    }
}
