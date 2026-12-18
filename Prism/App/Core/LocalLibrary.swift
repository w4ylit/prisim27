import AVFoundation
import CoreMedia
import UIKit

/// One file on the device, with everything the UI needs to render it like a
/// hi-fi player should: real codec, resolution and bitrate, not a guess.
struct Track: Identifiable, Hashable {
    let url: URL
    let title: String
    let artist: String
    let album: String
    let duration: TimeInterval
    let sampleRate: Double
    let bitDepth: Int
    let bitrateKbps: Int
    let format: String
    let artworkData: Data?
    /// Bytes on disk, for the storage rows.
    let sizeBytes: Int64

    var id: String { url.path }

    var artwork: UIImage? { artworkData.flatMap(UIImage.init(data:)) }

    var isLossless: Bool {
        ["FLAC", "ALAC", "WAV", "AIFF", "CAF"].contains(format)
    }

    /// Crest's readout: anything above CD (16/44.1) is hi-res.
    var isHiRes: Bool {
        isLossless && (sampleRate > 48_000 || bitDepth > 16)
    }

    var techLine: String {
        Fmt.techLine(format: format, bits: bitDepth, sampleRate: sampleRate, bitrateKbps: bitrateKbps)
    }

    var albumKey: String { album.isEmpty ? "Unknown Album" : album }

    var artistKey: String { artist.isEmpty ? "Unknown Artist" : artist }
}

/// A group of tracks sharing an album (or an artist), for the Library's grids.
struct TrackGroup: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let tracks: [Track]

    var artwork: UIImage? { tracks.first?.artwork }
    var isHiRes: Bool { tracks.contains { $0.isHiRes } }
}

/// Scans the folders the app can see (Documents + the Files app's On My iPhone
/// folder) and reads each file's real audio properties through AVFoundation.
final class LocalLibrary: ObservableObject {
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var isScanning = false
    @Published private(set) var lastScanError: String?

    /// Formats AVFoundation can decode on iOS 15. FLAC arrived in iOS 11;
    /// DSD/APE/WavPack need FFmpeg and are deliberately not claimed here.
    static let supportedExtensions: Set<String> = [
        "mp3", "m4a", "aac", "flac", "wav", "aiff", "aif", "aifc", "caf", "m4b",
    ]

    var albums: [TrackGroup] {
        Dictionary(grouping: tracks, by: { $0.albumKey })
            .map { key, items in
                let sorted = items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                return TrackGroup(
                    id: key,
                    title: key,
                    subtitle: sorted.first?.artistKey ?? "",
                    tracks: sorted
                )
            }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var artists: [TrackGroup] {
        Dictionary(grouping: tracks, by: { $0.artistKey })
            .map { key, items in
                TrackGroup(
                    id: key,
                    title: key,
                    subtitle: Fmt.count(Set(items.map { $0.albumKey }).count, "album"),
                    tracks: items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                )
            }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var totalBytes: Int64 {
        tracks.reduce(0) { $0 + $1.sizeBytes }
    }

    var hiResShare: Double {
        guard !tracks.isEmpty else { return 0 }
        return Double(tracks.filter { $0.isHiRes }.count) / Double(tracks.count)
    }

    var totalDuration: TimeInterval {
        tracks.reduce(0) { $0 + $1.duration }
    }

    /// Where imported files land: the app's Documents directory, which is also
    /// what the Files app shows under "On My iPhone → Prism".
    var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Copies picked files into the library folder, renaming rather than
    /// overwriting when the name is taken, then rescans.
    @discardableResult
    func importFiles(_ urls: [URL]) -> Int {
        var copied = 0
        for url in urls {
            let destination = Self.uniqueDestination(for: url.lastPathComponent, in: documentsURL)
            do {
                try FileManager.default.copyItem(at: url, to: destination)
                copied += 1
            } catch {
                // A failed copy must not stop the rest of the batch.
                continue
            }
        }
        if copied > 0 { scan() }
        return copied
    }

    /// `Song.flac` → `Song 2.flac` → `Song 3.flac` …
    static func uniqueDestination(for fileName: String, in folder: URL) -> URL {
        let fm = FileManager.default
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var candidate = folder.appendingPathComponent(fileName)
        var counter = 2
        while fm.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
            candidate = folder.appendingPathComponent(name)
            counter += 1
        }
        return candidate
    }

    func delete(_ track: Track) {
        try? FileManager.default.removeItem(at: track.url)
        scan()
    }

    func scan() {
        guard !isScanning else { return }
        isScanning = true
        lastScanError = nil

        let root = documentsURL
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let found = Self.audioFiles(under: root)
            var scanned: [Track] = []
            for url in found {
                if let track = Self.readTrack(at: url) {
                    scanned.append(track)
                }
            }
            let sorted = scanned.sorted {
                $0.artistKey == $1.artistKey
                    ? $0.albumKey.localizedStandardCompare($1.albumKey) == .orderedAscending
                    : $0.artistKey.localizedStandardCompare($1.artistKey) == .orderedAscending
            }
            DispatchQueue.main.async {
                self.tracks = sorted
                self.isScanning = false
                if sorted.isEmpty {
                    self.lastScanError = "No audio files in \(root.lastPathComponent). Import files from the Files app."
                }
            }
        }
    }

    private static func audioFiles(under root: URL) -> [URL] {
        let fm = FileManager.default
        guard let walker = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var urls: [URL] = []
        for case let url as URL in walker {
            let ext = url.pathExtension.lowercased()
            guard supportedExtensions.contains(ext) else { continue }
            urls.append(url)
        }
        return urls
    }

    /// Reads tags and real format properties. Uses the synchronous AVAsset
    /// accessors (deprecated on iOS 16 but the only spelling that exists on 15)
    /// off the main thread.
    private static func fileSize(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    private static func readTrack(at url: URL) -> Track? {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard asset.isPlayable || asset.isReadable else { return nil }

        let metadata = asset.commonMetadata
        func value(_ key: AVMetadataKey) -> String? {
            AVMetadataItem.metadataItems(from: metadata, withKey: key, keySpace: .common)
                .first?.stringValue?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // `withKey:` is `Any`, so the key must be spelled as an AVMetadataKey here.
        func data(_ key: AVMetadataKey) -> Data? {
            AVMetadataItem.metadataItems(from: metadata, withKey: key, keySpace: .common)
                .first?.dataValue
        }

        let title = value(.commonKeyTitle)
            ?? url.deletingPathExtension().lastPathComponent
        let artist = value(.commonKeyArtist) ?? value(.commonKeyAuthor) ?? ""
        let album = value(.commonKeyAlbumName) ?? ""
        let artworkData = data(.commonKeyArtwork)

        var sampleRate: Double = 0
        var bitDepth = 0
        var format = url.pathExtension.uppercased()
        var duration = CMTimeGetSeconds(asset.duration)

        if let file = try? AVAudioFile(forReading: url) {
            let processing = file.processingFormat
            sampleRate = processing.sampleRate

            if let id = file.fileFormat.settings[AVFormatIDKey] as? UInt32 {
                switch id {
                case kAudioFormatFLAC: format = "FLAC"
                case kAudioFormatAppleLossless: format = "ALAC"
                case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE: format = "AAC"
                case kAudioFormatMPEGLayer3: format = "MP3"
                case kAudioFormatLinearPCM:
                    switch url.pathExtension.lowercased() {
                    case "wav": format = "WAV"
                    case "aif", "aiff", "aifc": format = "AIFF"
                    case "caf": format = "CAF"
                    default: format = "PCM"
                    }
                case kAudioFormatOpus: format = "Opus"
                default: break
                }
            }

            if let depth = processing.settings[AVLinearPCMBitDepthKey] as? Int {
                bitDepth = depth
            } else if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(processing.formatDescription),
                      asbd.pointee.mBitsPerChannel > 0 {
                // CMFormatDescription has no Swift member for this; the ASBD
                // (which carries the real bit depth) comes from CoreMedia.
                bitDepth = Int(asbd.pointee.mBitsPerChannel)
            }

            if duration <= 0, processing.sampleRate > 0 {
                duration = Double(file.length) / processing.sampleRate
            }
        }

        var bitrateKbps = 0
        if let track = asset.tracks(withMediaType: .audio).first {
            let rate = track.estimatedDataRate
            if rate.isFinite, rate > 0 { bitrateKbps = Int((rate / 1000).rounded()) }
        }

        guard duration > 0 else { return nil }

        return Track(
            url: url,
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            sampleRate: sampleRate,
            bitDepth: bitDepth,
            bitrateKbps: bitrateKbps,
            format: format,
            artworkData: artworkData,
            sizeBytes: fileSize(at: url)
        )
    }
}
