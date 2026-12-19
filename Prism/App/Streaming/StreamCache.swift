import SwiftUI
import UIKit

/// Turns a catalogue row into a file the engine can play, and keeps it.
///
/// The engine plays files, not URLs, and that is not a limitation here: a
/// downloaded track is a track, it survives a reboot, and it plays from the
/// device when the network is gone. Cache eviction is deliberately absent for
/// now — a 2 GB SE will hold a few hundred tracks and the user can delete them
/// from the Files app.
@MainActor
final class StreamCache: ObservableObject {
    @Published private(set) var busyIDs: Set<String> = []
    @Published private(set) var lastError: String?

    static let shared = StreamCache()

    private let folder: URL
    private var artworkMemory: [String: Data] = [:]

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        folder = caches.appendingPathComponent("Streams", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func isBusy(_ id: String) -> Bool { busyIDs.contains(id) }

    /// A YouTube Music row: find playable audio for it, then treat it as any
    /// other track. Returns nil with `lastError` set when nothing matches well
    /// enough to play.
    /// A stand-in for a remote track, so the player can open on the tap rather
    /// than after the download. The URL is deliberately not a file: it can
    /// never be opened, and `AppState` refuses to count it as a play.
    func placeholder(for remote: RemoteTrack) -> Track {
        Track(
            url: URL(string: "prism-pending://track/\(remote.id)") ?? URL(fileURLWithPath: "/prism-pending"),
            title: remote.title,
            artist: remote.artist,
            album: remote.album,
            duration: remote.duration,
            sampleRate: 44_100,
            bitDepth: 0,
            bitrateKbps: 0,
            format: "AAC",
            artworkData: nil,
            sizeBytes: 0
        )
    }

    func track(for remote: RemoteTrack) async -> Track? {
        guard let song = await SourceMatcher.bestMatch(for: remote) else {
            lastError = "No playable source for \u{201C}\(remote.title)\u{201D}"
            return nil
        }
        return await track(for: song)
    }

    /// Downloads (once) and returns a `Track` ready for the player.
    func track(for song: SaavnSong) async -> Track? {
        guard !busyIDs.contains(song.id) else { return nil }
        busyIDs.insert(song.id)
        defer { busyIDs.remove(song.id) }

        do {
            let url = folder.appendingPathComponent("\(song.id).m4a")
            if !FileManager.default.fileExists(atPath: url.path) {
                let stream = try await JioSaavn.streamURL(for: song)
                let (temporary, response) = try await URLSession.shared.download(from: stream.url)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 200
                guard status == 200 else { throw JioSaavnError.http(status) }
                try? FileManager.default.removeItem(at: url)
                try FileManager.default.moveItem(at: temporary, to: url)
                bitrateFor(song.id, stream.kbps)
            }

            let artwork = await artworkData(for: song)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0

            return Track(
                url: url,
                title: song.title,
                artist: song.artist,
                album: song.album,
                duration: song.duration,
                sampleRate: 44_100,
                bitDepth: 0,
                bitrateKbps: bitrateFor(song.id, nil),
                format: "AAC",
                artworkData: artwork,
                sizeBytes: size
            )
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    // MARK: - Bits

    private var bitrates: [String: Int] = [:]
    @discardableResult
    private func bitrateFor(_ id: String, _ kbps: Int?) -> Int {
        if let kbps { bitrates[id] = kbps }
        return bitrates[id] ?? 0
    }

    private func artworkData(for song: SaavnSong) async -> Data? {
        if let cached = artworkMemory[song.id] { return cached }
        guard let url = song.artworkURL else { return nil }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let image = UIImage(data: data)
        else { return nil }
        // 500×500 is more than any surface here draws, and keeps the cache small.
        let side: CGFloat = 500
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        let jpeg = rendered.jpegData(compressionQuality: 0.82)
        artworkMemory[song.id] = jpeg
        return jpeg
    }
}
