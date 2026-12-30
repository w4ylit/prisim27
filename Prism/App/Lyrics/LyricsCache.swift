import Foundation
import GRDB

/// Lyrics found on the network, kept in a small SQLite database so the next play of the song does
/// not ask the websites again. Ported from Trop's `lyrics_cache` table (GPL-3.0). Only successful
/// lookups are kept: a miss is asked again next time, as it is in Trop.
final class LyricsCache {
    static let shared = LyricsCache()

    /// Keeps the table to its most recent rows.
    private static let capacity = 2000

    private let queue: DatabaseQueue?

    private struct Entry: Codable, FetchableRecord, PersistableRecord {
        static let databaseTableName = "lyrics_cache"
        var key: String
        var source: String
        var lines: String
        var storedAt: Double
    }

    private struct StoredWord: Codable {
        let start: Double
        let end: Double
        let text: String
    }

    private struct StoredLine: Codable {
        let time: Double
        let text: String
        let isTimed: Bool
        let words: [StoredWord]
        let backing: [String]?

        init(_ line: LyricLine) {
            time = line.time
            text = line.text
            isTimed = line.isTimed
            words = line.words.map { StoredWord(start: $0.start, end: $0.end, text: $0.text) }
            backing = line.backing.isEmpty ? nil : line.backing
        }

        var lyricLine: LyricLine {
            LyricLine(
                time: time,
                text: text,
                isTimed: isTimed,
                words: words.map { LyricWord(start: $0.start, end: $0.end, text: $0.text) },
                backing: backing ?? []
            )
        }
    }

    private init() {
        queue = LyricsCache.openQueue()
    }

    private static func openQueue() -> DatabaseQueue? {
        guard let folder = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else { return nil }
        guard let queue = try? DatabaseQueue(path: folder.appendingPathComponent("lyrics-cache.sqlite").path) else {
            return nil
        }
        var migrator = DatabaseMigrator()
        migrator.registerMigration("createLyricsCache") { db in
            try db.create(table: "lyrics_cache", ifNotExists: true) { t in
                t.column("key", .text).primaryKey()
                t.column("source", .text).notNull()
                t.column("lines", .text).notNull()
                t.column("storedAt", .double).notNull()
            }
        }
        try? migrator.migrate(queue)
        return queue
    }

    /// The key for one lookup: the provider, the song's metadata, and its video id when it has one.
    static func key(
        provider: OnlineLyricsProvider,
        title: String,
        artist: String,
        album: String,
        duration: TimeInterval,
        videoID: String?
    ) -> String {
        // "v2": results cached before the TTML fix showed raw markup, so they are not read back.
        ["v2", provider.rawValue, title, artist, album, String(Int(duration)), videoID ?? ""]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .joined(separator: "|")
    }

    func lookup(_ key: String) async -> LyricsDocument? {
        guard let queue else { return nil }
        guard let entry = try? await queue.read({ db in try Entry.fetchOne(db, key: key) }),
              let source = LyricsDocument.Source(rawValue: entry.source),
              let data = entry.lines.data(using: .utf8),
              let stored = try? JSONDecoder().decode([StoredLine].self, from: data) else { return nil }
        let lines = stored.map { $0.lyricLine }
        guard !lines.isEmpty else { return nil }
        return LyricsDocument(lines: lines, source: source)
    }

    func store(_ document: LyricsDocument, key: String) async {
        guard let queue, !document.lines.isEmpty else { return }
        let stored = document.lines.map(StoredLine.init)
        guard let data = try? JSONEncoder().encode(stored),
              let text = String(data: data, encoding: .utf8) else { return }
        let entry = Entry(
            key: key,
            source: document.source.rawValue,
            lines: text,
            storedAt: Date().timeIntervalSince1970
        )
        try? await queue.write { db in
            try entry.save(db)
            try db.execute(
                sql: "DELETE FROM lyrics_cache WHERE key NOT IN (SELECT key FROM lyrics_cache ORDER BY storedAt DESC LIMIT ?)",
                arguments: [LyricsCache.capacity]
            )
        }
    }
}
