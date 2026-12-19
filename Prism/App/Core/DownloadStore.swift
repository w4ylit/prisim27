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
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = support.appendingPathComponent("Downloads", isDirectory: true)
        indexURL = support.appendingPathComponent("downloads.json")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        load()
    }

    // MARK: - Reading

    func isDownloaded(_ track: Track) -> Bool {
        archive.entries.contains { $0.id == track.id }
    }

    func isDownloaded(id: String) -> Bool {
        archive.entries.contains { $0.id == id }
    }

    /// Holdings for one album, for the album screen's button.
    func downloadedCount(in group: TrackGroup) -> Int {
        group.tracks.filter { isDownloaded($0) }.count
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
                busyIDs.insert(track.id)
                if let entry = await keep(track) {
                    archive.entries.append(entry)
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
        }
    }

    func remove(_ track: Track) {
        archive.entries.removeAll { $0.id == track.id }
        let file = folder.appendingPathComponent(track.url.lastPathComponent)
        try? FileManager.default.removeItem(at: file)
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
