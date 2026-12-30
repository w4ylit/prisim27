import Foundation

/// Taking the kept music out of the app.
///
/// Downloads live in `Application Support/Downloads` under hashed names, which is fine for a
/// player and useless to anything else — a folder of `a3f19c…m4a` is not a library. This
/// stages a second copy in `Caches/Export`, with the names a person and every other player
/// expect: `Artist/Album/Title.m4a`, the album cover beside it, the lyrics sidecar, and a
/// playlist that lists them in order. Caches, deliberately: a staged copy must never be
/// picked up by the library scanner and become a second copy of everything.
///
/// The copy runs off the main thread one file at a time, because a kept album is tens of
/// megabytes and a blocking copy of twelve of them is a frozen screen.
@MainActor
final class ExportStore: ObservableObject {
    static let shared = ExportStore()

    enum Stage: Equatable {
        case idle
        case staging
        case ready
        case failed(String)
    }

    @Published private(set) var stage: Stage = .idle
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published private(set) var bytes: Int64 = 0
    /// The staged folder — what gets handed to the share sheet.
    @Published private(set) var folder: URL?

    var isStaging: Bool { stage == .staging }

    /// One track, as the export sees it.
    private struct Plan {
        let source: URL
        let destination: URL
        let lyrics: URL?
        let lyricsDestination: URL
        let title: String
        let artist: String
        let album: String
        let duration: TimeInterval
        let bitrateKbps: Int
        let format: String
        let artwork: Data?
    }

    /// Everything in the export, so a second call cannot run over the first.
    private var working = false
    /// Set when the sheet closes mid-copy: the folder goes rather than finishing for a screen
    /// that is no longer there.
    private var cancelled = false

    // MARK: - Building

    /// Exports the songs it is given, and only the ones kept offline: a local file the person
    /// added is never in the downloads store, so it cannot go out even if a caller passes it.
    func prepare(_ selection: [Track], folders: Bool, playlist: Bool, includeArtwork: Bool) async {
        guard !working else { return }

        let tracks = selection.filter {
            !LocalPlayer.isPending($0) && DownloadStore.shared.isDownloaded($0)
        }
        guard !tracks.isEmpty else {
            stage = .failed("There is nothing kept offline to export yet.")
            return
        }

        working = true
        cancelled = false
        defer { working = false }
        stage = .staging
        done = 0
        total = tracks.count
        bytes = 0
        folder = nil

        Self.clearOldExports()
        let root = Self.newExportFolder()

        let plans = Self.plans(for: tracks, root: root, folders: folders)
        let fm = FileManager.default

        for plan in plans {
            // Off the main thread: `copyItem` on a 40 MB file is a visible stall.
            await Task.detached(priority: .utility) {
                try? fm.createDirectory(
                    at: plan.destination.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try? fm.copyItem(at: plan.source, to: plan.destination)
                if let lyrics = plan.lyrics {
                    try? fm.copyItem(at: lyrics, to: plan.lyricsDestination)
                }
            }.value
            done += 1
            if cancelled {
                try? FileManager.default.removeItem(at: root)
                stage = .idle
                done = 0
                total = 0
                return
            }
        }

        if includeArtwork {
            writeCovers(plans, root: root, folders: folders)
        }
        if playlist {
            writePlaylist(plans, root: root)
        }
        writeManifest(plans, root: root)

        bytes = Self.size(of: root)
        folder = root
        stage = .ready
        Trace.mark("export.ready \(plans.count) files \(bytes / 1_048_576) MB")
    }

    /// Deletes the staged copy. Called when the sheet closes: the share sheet has already
    /// taken what it needs by then, and a second copy of the whole library is not something
    /// to leave on a phone by accident.
    func discard() {
        cancelled = true
        if let folder, folder.path.contains("/Caches/Export/") {
            try? FileManager.default.removeItem(at: folder)
        }
        folder = nil
        stage = .idle
        done = 0
        total = 0
        bytes = 0
    }

    // MARK: - The files

    private static func plans(for tracks: [Track], root: URL, folders: Bool) -> [Plan] {
        var used = Set<String>()
        return tracks.map { track in
            let artist = safeName(track.artist, fallback: "Unknown Artist")
            let album = safeName(track.album, fallback: "Unknown Album")
            var directory = root
            if folders {
                directory = root.appendingPathComponent(artist, isDirectory: true)
                    .appendingPathComponent(album, isDirectory: true)
            }
            let ext = track.url.pathExtension.isEmpty ? "m4a" : track.url.pathExtension
            let base = safeName(track.title, fallback: "Track")
            var candidate = base + "." + ext
            var counter = 2
            while used.contains(directory.appendingPathComponent(candidate).path) {
                candidate = "\(base) (\(counter))." + ext
                counter += 1
            }
            let destination = directory.appendingPathComponent(candidate)
            used.insert(destination.path)

            let lyrics = track.url.deletingPathExtension().appendingPathExtension("lrc")
            let hasLyrics = FileManager.default.fileExists(atPath: lyrics.path)

            return Plan(
                source: track.url,
                destination: destination,
                lyrics: hasLyrics ? lyrics : nil,
                lyricsDestination: destination.deletingPathExtension().appendingPathExtension("lrc"),
                title: track.title,
                artist: track.artist,
                album: track.album,
                duration: track.duration,
                bitrateKbps: track.bitrateKbps,
                format: track.format,
                artwork: track.artworkData
            )
        }
    }

    /// One cover per album, not one per track: a record's sleeve belongs beside the record.
    private func writeCovers(_ plans: [Plan], root: URL, folders: Bool) {
        var written = Set<String>()
        for plan in plans {
            guard let artwork = plan.artwork else { continue }
            let albumKey = plan.album.isEmpty ? plan.title : plan.album
            guard written.insert(albumKey).inserted else { continue }

            let directory = folders
                ? plan.destination.deletingLastPathComponent()
                : root
            let name = folders
                ? "cover.jpg"
                : Self.safeName("\(plan.artist) - \(plan.album)", fallback: "cover") + ".jpg"
            try? artwork.write(to: directory.appendingPathComponent(name))
        }
    }

    /// `.m3u8`, because it is the one playlist format every other player reads and it is
    /// plain text. Paths are relative, so the folder can be moved and still play.
    private func writePlaylist(_ plans: [Plan], root: URL) {
        var lines = ["#EXTM3U"]
        for plan in plans {
            let path = plan.destination.path.replacingOccurrences(of: root.path + "/", with: "")
            let label = plan.artist.isEmpty ? plan.title : "\(plan.artist) - \(plan.title)"
            lines.append("#EXTINF:\(Int(plan.duration.rounded())),\(label)")
            lines.append(path)
        }
        let text = lines.joined(separator: "\n") + "\n"
        try? text.write(
            to: root.appendingPathComponent("Prism Export.m3u8"),
            atomically: true,
            encoding: .utf8
        )
    }

    /// The same facts as text, for anything that would rather read a file than a folder.
    private func writeManifest(_ plans: [Plan], root: URL) {
        let entries = plans.map { plan -> [String: Any] in
            [
                "file": plan.destination.path.replacingOccurrences(of: root.path + "/", with: ""),
                "title": plan.title,
                "artist": plan.artist,
                "album": plan.album,
                "duration": plan.duration,
                "bitrateKbps": plan.bitrateKbps,
                "format": plan.format,
            ]
        }
        guard let data = try? JSONSerialization.data(
            withJSONObject: ["app": "Prism", "exported": ISO8601DateFormatter().string(from: Date()), "tracks": entries],
            options: [.prettyPrinted, .sortedKeys]
        ) else { return }
        try? data.write(to: root.appendingPathComponent("Prism Export.json"))
    }

    // MARK: - Folders

    private static func exportRoot() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("Export", isDirectory: true)
    }

    private static func newExportFolder() -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        let name = "Prism Export " + formatter.string(from: Date())
        let url = exportRoot().appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func clearOldExports() {
        let root = exportRoot()
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil
        ) else { return }
        for url in contents {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func size(of root: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
            total += size
        }
        return total
    }

    /// A name a filesystem will take. The catalogue's titles carry slashes, colons and
    /// question marks, and one of them in a path is a copy that silently fails.
    static func safeName(_ text: String, fallback: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleaned = trimmed.components(separatedBy: forbidden).joined(separator: "-")
        let collapsed = cleaned
            .replacingOccurrences(of: "- -", with: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: "- "))
        return collapsed.isEmpty ? fallback : String(collapsed.prefix(120))
    }
}
