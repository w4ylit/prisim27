import Foundation

/// The scan, remembered.
///
/// Every launch used to walk the Documents folder and re-parse every file —
/// `AVURLAsset` loads, `AVAudioFile` opens, FLAC tag walks, artwork decode. On
/// an SE with a real library that is seconds of work before the first row
/// appears, and it is the same "busy doing work nobody asked for" shape as the
/// stall that got the app killed by the watchdog twice.
///
/// So: a snapshot keyed on path + size + modification date. Unchanged files are
/// reused without being opened; changed ones are re-read; vanished ones drop
/// out. Crest keeps a SQLite table for this; a property list is enough while the
/// library is a folder of files.
///
/// Artwork is stored **once per album**, not once per track — a thousand tracks
/// across a hundred albums is a hundred covers, not a thousand.
enum LibraryIndex {
    struct Snapshot: Codable {
        var version = 1
        var stamps: [String: String] = [:]
        var tracks: [Track] = []
        var artwork: [String: Data] = [:]
    }

    /// A file's identity for cache purposes: size and modification date. A
    /// re-tag changes the date, which is exactly when the tags need re-reading.
    static func stamp(for url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = values?.fileSize ?? 0
        let modified = Int(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)
        return "\(size)-\(modified)"
    }

    static var url: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Prism", isDirectory: true)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return support.appendingPathComponent("library.plist")
    }

    static func load(from location: URL? = nil) -> Snapshot? {
        guard let data = try? Data(contentsOf: location ?? url) else { return nil }
        guard let snapshot = try? PropertyListDecoder().decode(Snapshot.self, from: data) else { return nil }
        return snapshot.version == 1 ? snapshot : nil
    }

    static func save(_ snapshot: Snapshot, to location: URL? = nil) {
        guard let data = try? PropertyListEncoder().encode(snapshot) else { return }
        do {
            try data.write(to: location ?? url, options: .atomic)
        } catch {
            // A failed cache write is not a failed scan.
            Trace.mark("index.save.failed")
        }
    }

    /// Re-attaches the per-album artwork to tracks that were stored without it.
    static func rehydrate(_ snapshot: Snapshot) -> [Track] {
        snapshot.tracks.map { stored -> Track in
            guard stored.artworkData == nil else { return stored }
            var track = stored
            track.artworkData = snapshot.artwork[stored.albumKey]
            return track
        }
    }
}
