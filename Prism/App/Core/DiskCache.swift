import CryptoKit
import Foundation

/// A size-limited file cache in Library/Caches.
///
/// Eviction: when the folder passes 90% of its limit, the least recently used files are removed
/// until it is down to 80%. "Used" is the file's modification date, which a read moves forward.
/// Oldest first, not heaviest: an old cover is the one the listener is least likely to want again,
/// and a big one is not a reason to drop a small one that is still on screen.
final class DiskCache {
    private let folder: URL
    private let limit: Int64
    private let queue = DispatchQueue(label: "prism.diskcache", qos: .utility)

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
        for entry in entries.sorted(by: { $0.date < $1.date }) where total > target {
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
