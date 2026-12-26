import Foundation
import UIKit

/// The music that lives on the device on purpose.
///
/// A stream cache is an optimisation — it can be purged, and `LibraryIndex` never
/// mentions it. This is the opposite: files the listener asked to keep, in their
/// own folder, with their own index, so they survive a cache clear and are the
/// only thing an offline app can play.
///
/// Downloads are ordinary `Track`s once they land, which is why nothing else in
/// the app needs to know they came from the network: `mergeIntoLibrary` hands them
/// to the library and every screen already knows what to do with a track.
@MainActor
final class DownloadStore: ObservableObject {
    static let shared = DownloadStore()

    /// Everything downloaded, as playable tracks.
    @Published private(set) var tracks: [Track] = []
    /// Progress for the UI: done / total, zero when idle.
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    /// The song being kept right now. Shown on the Downloads screen as the active row.
    @Published private(set) var currentTitle: String?

    var isBusy: Bool { total > 0 }

    private struct Entry: Codable {
        let id: String
        let fileName: String
        let title: String
        let artist: String
        let album: String
        let duration: TimeInterval
        let bitrateKbps: Int
        let format: String
        let sizeBytes: Int64
    }

    private struct Archive: Codable {
        var entries: [Entry] = []
        /// One JPEG per album: ten tracks from one record must not store ten
        /// copies of the same cover.
        var artwork: [String: Data] = [:]
    }

    private let folder: URL
    private let indexURL: URL
    private var archive = Archive()
    private var busyIDs: Set<String> = []

    private init() {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        // Offline songs live in the Prism folder in Documents, which the Files app shows under
        // On My iPhone → Prism. The index stays in Application Support: it is the app's, not the
        // person's.
        folder = documents.appendingPathComponent("Prism", isDirectory: true)
        indexURL = support.appendingPathComponent("downloads.json")
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        Self.moveLegacyDownloads(from: support.appendingPathComponent("Downloads", isDirectory: true), to: folder)
        load()
        recoverOrphans()
    }

    /// Songs downloaded before the move to Documents keep their files: each one is moved across once,
    /// and the old folder goes when it is empty. A file already at the new place is left alone.
    private static func moveLegacyDownloads(from legacy: URL, to folder: URL) {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil) else { return }
        for file in contents {
            let destination = folder.appendingPathComponent(file.lastPathComponent)
            if !fm.fileExists(atPath: destination.path) {
                try? fm.moveItem(at: file, to: destination)
            }
        }
        if (try? fm.contentsOfDirectory(atPath: legacy.path))?.isEmpty ?? false {
            try? fm.removeItem(at: legacy)
        }
    }

    // MARK: - Reading

    /// A download is recognised by the id it was saved under, or by the file it is kept as. A
    /// track from the Downloads list carries its file's own path as its id, which is not the id
    /// the download was saved under, so the file name is what matches it.
    func isDownloaded(_ track: Track) -> Bool {
        let file = track.url.lastPathComponent
        return archive.entries.contains { $0.id == track.id || $0.fileName == file }
    }

    func isDownloaded(id: String) -> Bool {
        archive.entries.contains { $0.id == id }
    }

    /// Holdings for one album, for the album screen's button.
    func downloadedCount(in group: TrackGroup) -> Int {
        group.tracks.filter { isDownloaded($0) }.count
    }

    /// The identity a page has before it has resolved anything: an artist and a title. Ids only
    /// exist once a song has a file, so a remote album's key cannot ask by id.
    static func key(artist: String, title: String) -> String {
        "\(artist)|\(title)".lowercased()
    }

    func downloadedKeys() -> Set<String> {
        Set(archive.entries.map { DownloadStore.key(artist: $0.artist, title: $0.title) })
    }

    // MARK: - Writing

    /// Keeps these tracks on the device. Anything already here is left alone, and
    /// anything that cannot be resolved is skipped rather than failing the batch.
    func download(_ source: [Track]) {
        let todo = source.filter { !isDownloaded($0) && !busyIDs.contains($0.id) }
        guard !todo.isEmpty else { return }

        total = todo.count
        done = 0
        Trace.mark("download.start \(todo.count)")

        Task {
            for track in todo {
                currentTitle = track.title
                busyIDs.insert(track.id)
                if let entry = await keep(track) {
                    archive.entries.append(entry)
                    // The words travel with the file, so an offline track is
                    // offline in every sense, not just audible.
                    await attachLyrics(for: track, storedAs: entry.fileName)
                    if let art = track.artworkData, archive.artwork[entry.album] == nil {
                        archive.artwork[entry.album] = art
                    }
                }
                busyIDs.remove(track.id)
                done += 1
            }
            persist()
            rebuild()
            Trace.mark("download.done \(archive.entries.count) kept")
            done = 0
            total = 0
            currentTitle = nil
        }
    }

    /// Downloads a set and returns when the last one lands.
    ///
    /// `download` is deliberately fire-and-forget; a page that shows the work as a state on a
    /// key — grey while it is happening, the record's own colour when it is done — needs the
    /// end of it. `total` is set before the first file is touched and cleared after the last,
    /// so waiting on it is waiting on the real work rather than on a timer.
    func downloadAndWait(_ source: [Track]) async {
        download(source)
        while total > 0 {
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    /// Files left behind by an earlier installation, adopted rather than stranded.
    ///
    /// A reinstall can keep the container and lose the archive that described it —
    /// the audio is all there and nothing knows it. Anything in the folder that no
    /// entry claims is adopted with what the filesystem can tell us: name, format,
    /// size. Duration and bitrate come back when it plays.
    func recoverOrphans() {
        let known = Set(archive.entries.map { $0.fileName })
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        var added = 0
        for url in contents where !known.contains(url.lastPathComponent) {
            let ext = url.pathExtension.lowercased()
            guard !ext.isEmpty, ext != "lrc" else { continue }
            let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            guard size > 0 else { continue }
            let title = url.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "_", with: " ")
            archive.entries.append(
                Entry(
                    id: url.path,
                    fileName: url.lastPathComponent,
                    title: title,
                    artist: "",
                    album: "",
                    duration: 0,
                    bitrateKbps: 0,
                    format: ext.uppercased(),
                    sizeBytes: size
                )
            )
            added += 1
        }

        if added > 0 {
            persist()
            rebuild()
            Trace.mark("download.recovered \(added)")
        }
    }

    /// Writes the lyrics next to the kept file, and next to the original when it is
    /// not already there, so the library reads the same sheet the download carries.
    private func attachLyrics(for track: Track, storedAs fileName: String) async {
        guard LyricsProvider.load(for: track) == nil else { return }
        guard let document = await RemoteLyrics.fetch(
            title: track.title,
            artist: track.artist,
            album: track.album,
            duration: track.duration
        ), !document.lines.isEmpty else { return }

        let text = Self.lrcText(from: document)
        let sidecar = folder
            .appendingPathComponent((fileName as NSString).deletingPathExtension)
            .appendingPathExtension("lrc")
        try? text.write(to: sidecar, atomically: true, encoding: .utf8)

        let beside = track.url.deletingPathExtension().appendingPathExtension("lrc")
        if !FileManager.default.fileExists(atPath: beside.path) {
            try? text.write(to: beside, atomically: true, encoding: .utf8)
        }
        Trace.mark("lyrics.saved \(fileName.prefix(18))")
    }

    /// Back to LRC, which is the one lyric format every other player reads.
    static func lrcText(from document: LyricsDocument) -> String {
        document.lines.flatMap { line -> [String] in
            guard line.isTimed else { return [line.text] }
            let minutes = Int(line.time) / 60
            let seconds = line.time - Double(minutes * 60)
            let lead = String(format: "[%02d:%05.2f]%@", minutes, seconds, line.text)
            return [lead] + line.backing.map { "[bg:\($0)]" }
        }
        .joined(separator: "\n")
    }

    func remove(_ track: Track) {
        archive.entries.removeAll { $0.id == track.id }
        let file = folder.appendingPathComponent(track.url.lastPathComponent)
        try? FileManager.default.removeItem(at: file)
        // The lyrics went with the file; they leave with it.
        let sidecar = folder
            .appendingPathComponent((track.url.lastPathComponent as NSString).deletingPathExtension)
            .appendingPathExtension("lrc")
        try? FileManager.default.removeItem(at: sidecar)
        persist()
        rebuild()
    }

    /// What the downloads occupy on disk, summed from the files themselves.
    /// Asking the filesystem rather than storing a number means a restore or a
    /// cleanup cannot leave the readout lying.
    var bytesOnDisk: Int64 {
        archive.entries.reduce(Int64(0)) { total, entry in
            let url = folder.appendingPathComponent(entry.fileName)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
            return total + size
        }
    }

    /// Re-creates the playable list. A file that has gone missing (a restore, a
    /// cleanup) drops out rather than staying as an entry that cannot play.
    private func rebuild() {
        let alive = archive.entries.filter { entry in
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(entry.fileName).path)
        }
        if alive.count != archive.entries.count {
            archive.entries = alive
            persist()
        }

        tracks = alive.map { entry in
            Track(
                url: folder.appendingPathComponent(entry.fileName),
                title: entry.title,
                artist: entry.artist,
                album: entry.album,
                duration: entry.duration,
                sampleRate: 44_100,
                bitDepth: 0,
                bitrateKbps: entry.bitrateKbps,
                format: entry.format,
                artworkData: archive.artwork[entry.album],
                sizeBytes: entry.sizeBytes
            )
        }
    }

    // MARK: - One track

    private func keep(_ track: Track) async -> Entry? {
        guard let source = await file(for: track) else {
            Trace.mark("download.skipped \(track.title.prefix(20))")
            return nil
        }

        let ext = source.pathExtension.isEmpty ? "m4a" : source.pathExtension
        let name = Self.fileName(for: track.id) + "." + ext
        let destination = folder.appendingPathComponent(name)

        if !FileManager.default.fileExists(atPath: destination.path) {
            do {
                try FileManager.default.copyItem(at: source, to: destination)
            } catch {
                Trace.mark("download.copy failed: \(error.localizedDescription.prefix(30))")
                return nil
            }
        }

        let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
        return Entry(
            id: track.id,
            fileName: name,
            title: track.title,
            artist: track.artist,
            album: track.album,
            duration: track.duration,
            bitrateKbps: track.bitrateKbps,
            format: track.format,
            sizeBytes: size
        )
    }

    /// The bytes behind a track, whether it is already a local file or still a
    /// name the streaming layer has to fetch.
    private func file(for track: Track) async -> URL? {
        if track.url.isFileURL, FileManager.default.fileExists(atPath: track.url.path) {
            return track.url
        }
        guard LocalPlayer.isPending(track) else { return nil }

        let resolved: Track? = await withCheckedContinuation { continuation in
            RemoteAutoplay.shared.resolve(track) { continuation.resume(returning: $0) }
        }
        guard let resolved, FileManager.default.fileExists(atPath: resolved.url.path) else { return nil }
        return resolved.url
    }

    // MARK: - Index

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode(Archive.self, from: data)
        else {
            rebuild()
            return
        }
        archive = decoded
        rebuild()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(archive) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    /// A stable, filesystem-safe name. The id can be a path or a URL scheme, so
    /// it is hashed rather than trusted.
    private static func fileName(for id: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in id.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
