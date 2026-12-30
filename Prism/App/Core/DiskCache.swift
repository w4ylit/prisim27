import CryptoKit
import Foundation

/// A size-limited file cache in Library/Caches.
///
/// Eviction: when the folder passes 90% of its limit, files are removed until it is down to 80%.
/// Files nobody asked for lately go first, oldest first: "used" is the file's modification date,
/// which a read moves forward. Files on the priority list (see `setPriority`) go last, and the
/// least wanted of those go first. Oldest first, not heaviest: a big file is not a reason to drop
/// a small one that is still on screen.
final class DiskCache {
    private let folder: URL
    private let limit: Int64
    private let queue = DispatchQueue(label: "prism.diskcache", qos: .utility)
    /// File name -> rank, lower is more wanted. Only read and written on `queue`.
    private var priority: [String: Int] = [:]

    init(name: String, limit: Int64) {
        self.limit = limit
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        folder = caches.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func file(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        return folder.appendingPathComponent(digest.map { String(format: "%02x", $0) }.joined())
    }

    /// The stored bytes for `key`, or nil. A hit counts as a use.
    func data(for key: String) -> Data? {
        let url = file(for: key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return data
    }

    /// The keys the listener wants most, most wanted first. Anything not on the list is evicted before
    /// anything on it, so what is on screen and what is queued survives a trim. Replaces the last list.
    func setPriority(_ keys: [String]) {
        queue.async { [self] in
            var ranks: [String: Int] = [:]
            for (index, key) in keys.enumerated() {
                let name = file(for: key).lastPathComponent
                if ranks[name] == nil { ranks[name] = index }
            }
            priority = ranks
        }
    }

    /// Saves `data` for `key`, then trims if the folder is close to its limit. Written off the caller's thread.
    func store(_ data: Data, for key: String) {
        let url = file(for: key)
        queue.async { [self] in
            try? data.write(to: url, options: .atomic)
            trimIfNeeded()
        }
    }

    private func trimIfNeeded() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) else { return }
        let entries: [(url: URL, date: Date, size: Int64)] = files.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return (url, values.contentModificationDate ?? .distantPast, Int64(values.fileSize ?? 0))
        }
        var total = entries.reduce(Int64(0)) { $0 + $1.size }
        let start = Int64(Double(limit) * 0.9)
        let target = Int64(Double(limit) * 0.8)
        guard total > start else { return }
        // Least wanted first: unlisted files (rank nil), then the highest ranks; within a rank, oldest first.
        let order = entries.sorted { a, b in
            let ra = priority[a.url.lastPathComponent] ?? Int.max
            let rb = priority[b.url.lastPathComponent] ?? Int.max
            if ra != rb { return ra > rb }
            return a.date < b.date
        }
        for entry in order where total > target {
            try? fm.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}

/// The caches the listener sees: covers and artwork, in one 192 MB budget. The rest of what is seen
/// (the GET metadata) is in URLCache's 64 MB, set in `PrismApp`. Together 256 MB, as the owner asked.
enum ContentCache {
    static let covers = DiskCache(name: "Covers", limit: 192 * 1024 * 1024)
}
