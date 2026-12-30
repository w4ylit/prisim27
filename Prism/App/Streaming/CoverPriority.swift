import Foundation

/// What the listener is looking at and what is coming up, turned into the artwork cache's priority list.
///
/// The list is ranked, most wanted first:
/// 1. the next few songs in the queue (the one that plays next is the cover that must not vanish),
/// 2. the covers on screen, most recently shown first,
/// 3. the rest of the queue, in its order.
///
/// Anything not on the list is the first to go when the cache is trimmed. The list is pushed to
/// `ContentCache.covers` each time it changes, so a trim always uses the current ranking.
final class CoverPriority {
    static let shared = CoverPriority()

    /// How many of the queue's first songs go before what is on screen.
    private let nextUp = 5
    /// How many on-screen covers are remembered. Scrolled-past rows beyond this are not protected.
    private let visibleLimit = 60
    /// How many queued covers are kept in the list.
    private let queueLimit = 200

    private let lock = NSLock()
    /// Cache keys, most recently shown first.
    private var visible: [String] = []
    /// Cache keys with their place in the queue. Sorted by place when read.
    private var queued: [(order: Int, key: String)] = []
    /// The next place a song can take in the queue.
    private var nextOrder = 0

    /// A cover was shown on screen. Moves it to the front of the on-screen list.
    static func sawCover(_ key: String) {
        shared.lock.lock()
        shared.visible.removeAll { $0 == key }
        shared.visible.insert(key, at: 0)
        if shared.visible.count > shared.visibleLimit {
            shared.visible.removeLast(shared.visible.count - shared.visibleLimit)
        }
        shared.publishLocked()
        shared.lock.unlock()
    }

    /// A queued song's cover, at its place in the queue.
    static func queue(_ key: String, order: Int) {
        shared.lock.lock()
        shared.queued.removeAll { $0.key == key }
        shared.queued.append((order, key))
        shared.queued.sort { $0.order < $1.order }
        if shared.queued.count > shared.queueLimit {
            shared.queued.removeLast(shared.queued.count - shared.queueLimit)
        }
        shared.publishLocked()
        shared.lock.unlock()
    }

    /// Reserves `count` places at the end of the queue and returns the first one.
    static func reserve(_ count: Int) -> Int {
        shared.lock.lock()
        defer { shared.lock.unlock() }
        let first = shared.nextOrder
        shared.nextOrder += max(1, count)
        return first
    }

    /// A new queue has started: the old one's covers stop being protected.
    static func resetQueue() {
        shared.lock.lock()
        shared.queued = []
        shared.nextOrder = 0
        shared.publishLocked()
        shared.lock.unlock()
    }

    /// Builds the ranked list and gives it to the cache. Called with the lock held.
    private func publishLocked() {
        let queueKeys = queued.map(\.key)
        let head = Array(queueKeys.prefix(nextUp))
        let tail = Array(queueKeys.dropFirst(nextUp))
        let ranked = head + visible + tail
        ContentCache.covers.setPriority(ranked)
    }
}
