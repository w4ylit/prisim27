import AVFoundation
import CoreMedia
import UIKit

/// One file on the device, with everything the UI needs to render it like a
/// hi-fi player should: real codec, resolution and bitrate, not a guess.
struct Track: Identifiable, Hashable, Codable {
    var url: URL
    let title: String
    /// Filled in from a lyric source when a streamed song came without them. See `adoptMetadata`.
    var artist: String
    var album: String
    let duration: TimeInterval
    let sampleRate: Double
    let bitDepth: Int
    let bitrateKbps: Int
    let format: String
    /// Cached, not immutable: the index stores artwork once per album and
    /// re-attaches it when the library is read back.
    var artworkData: Data?
    /// Bytes on disk, for the storage rows.
    let sizeBytes: Int64
    /// ReplayGain from the tags, when the rip carries it. Read by `FlacTags`;
    /// applied as a preamp when the setting is on.
    var replayGainTrack: Double? = nil
    var replayGainAlbum: Double? = nil
    /// The track's peak, linear (1.0 is full scale), from the same tags. Caps the gain so a boosted
    /// song never goes past full scale.
    var replayGainTrackPeak: Double? = nil
    /// The album's YouTube Music page, for a streamed song. Opening the album from the player
    /// goes to this page rather than searching for the album by name.
    var albumID: String? = nil
    /// The first artist's channel page, for a streamed song. The player opens the artist from it.
    var artistID: String? = nil
    /// The channel of each artist on the song, by name, for the main and the featured artists.
    var artistLinks: [String: String] = [:]
    /// The YouTube video id of a streamed song. Online lyrics that are keyed by video read it.
    var videoID: String? = nil
    /// The covers a streamed song can show, one per source. The player reads the one the
    /// Settings source names, and reads it again when that setting changes.
    var youTubeArtwork: URL? = nil
    var jioSaavnArtwork: URL? = nil

    /// Headers for a streamed song's audio requests: the User-Agent its address was minted under.
    var streamHeaders: [String: String]? = nil
    /// Identifies a streamed song. Its address is shared by every stream on its host, so the id
    /// cannot come from the path.
    var streamKey: String? = nil

    var id: String { streamKey ?? url.path }

    /// Decoded artwork, cached by track. `artwork` used to decode the JPEG on
    /// every access, and the player redraws five times a second — that alone
    /// was most of the scrolling and playback jank on an SE.
    var artwork: UIImage? {
        if let cached = ArtworkCache.shared.object(forKey: id as NSString) { return cached }
        guard let data = artworkData, let image = UIImage(data: data) else { return nil }
        ArtworkCache.shared.setObject(image, forKey: id as NSString)
        return image
    }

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

    /// Adds the picked files where they are. Nothing is copied: the library keeps a bookmark to
    /// each file and plays it from its own location, then rescans.
    @discardableResult
    func importFiles(_ urls: [URL]) -> Int {
        var added = 0
        for url in urls where Self.supports(url) {
            if ExternalFiles.add(url) { added += 1 }
        }
        if added > 0 { scan() }
        return added
    }

    private static func supports(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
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

    /// A file inside the app's folders is deleted. A file added from elsewhere is only
    /// forgotten: it was never the app's, so it stays where the person keeps it.
    func delete(_ track: Track) {
        if track.url.path.hasPrefix(documentsURL.path) {
            try? FileManager.default.removeItem(at: track.url)
        } else {
            ExternalFiles.remove(track.url)
        }
        scan()
    }

    /// Downloads are library tracks once they exist: same type, same screens.
    /// Anything already present (a file the scanner also found) is left alone.
    func mergeDownloads(_ downloaded: [Track]) {
        let existing = Set(tracks.map(\.id))
        let additions = downloaded.filter { !existing.contains($0.id) }
        guard !additions.isEmpty else { return }
        tracks = Self.sorted(tracks + additions)
        Trace.mark("library.merged \(additions.count) downloads")
    }

    func scan() {
        guard !isScanning else { return }
        isScanning = true
        lastScanError = nil

        let root = documentsURL
        // Read on the calling thread: it opens the access the added files need before any of them
        // is read on the background queue below.
        let external = ExternalFiles.resolved()

        // First frame first: if the snapshot exists, the library is on screen
        // before a single file is opened. The scan then reconciles underneath.
        if tracks.isEmpty, let snapshot = LibraryIndex.load(), !snapshot.tracks.isEmpty {
            tracks = Self.sorted(LibraryIndex.rehydrate(snapshot))
            Trace.mark("scan.fromCache (\(snapshot.tracks.count) tracks)")
        }

        Trace.mark("scan.begin")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let previous = LibraryIndex.load()
            let cached = Dictionary(uniqueKeysWithValues: (previous?.tracks ?? []).map { ($0.url.path, $0) })

            let found = Self.audioFiles(under: root)
            var scanned: [Track] = []
            scanned.reserveCapacity(found.count)
            var stamps: [String: String] = [:]
            var artwork: [String: Data] = [:]
            var reused = 0
            var parsed = 0

            for url in found {
                let stamp = LibraryIndex.stamp(for: url)
                let path = url.path
                if let stored = cached[path], previous?.stamps[path] == stamp {
                    // Unchanged since the last scan: no asset load, no open.
                    var track = stored
                    track.artworkData = previous?.artwork[stored.albumKey]
                    scanned.append(track)
                    stamps[path] = stamp
                    reused += 1
                } else if let track = Self.readTrack(at: url) {
                    scanned.append(track)
                    stamps[path] = stamp
                    parsed += 1
                } else {
                    continue
                }
                if let data = scanned[scanned.count - 1].artworkData {
                    artwork[scanned[scanned.count - 1].albumKey] = data
                }
            }

            // Added files are read every time and kept out of the index: they are not in the
            // app's folder, so the index cannot promise they will still resolve on the next launch.
            let added = external.compactMap { Self.readTrack(at: $0) }
            let sorted = Self.sorted(scanned + added)
            // Stored without artwork: one copy per album, re-attached on load. Only the app's own
            // folder goes in the index.
            let indexed = Self.sorted(scanned)
            var stripped: [Track] = []
            stripped.reserveCapacity(indexed.count)
            for track in indexed {
                var copy = track
                copy.artworkData = nil
                stripped.append(copy)
            }
            LibraryIndex.save(.init(stamps: stamps, tracks: stripped, artwork: artwork))

            Trace.mark("scan.end (\(sorted.count) tracks, \(reused) cached, \(parsed) read)")
            DispatchQueue.main.async {
                self.tracks = sorted
                self.isScanning = false
                if sorted.isEmpty {
                    self.lastScanError = "No audio files in \(root.lastPathComponent). Import files from the Files app."
                }
            }
        }
    }

    /// One ordering for the whole app: artist, then album, both in the read
    /// order a person expects rather than ASCII order.
    static func sorted(_ tracks: [Track]) -> [Track] {
        tracks.sorted {
            $0.artistKey == $1.artistKey
                ? $0.albumKey.localizedStandardCompare($1.albumKey) == .orderedAscending
                : $0.artistKey.localizedStandardCompare($1.artistKey) == .orderedAscending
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
    /// Artwork is stored at display size, not at the resolution the cover came
    /// in at: a 3000pt PNG is 30 MB decoded, and the library holds one per row.
    private static func shrinkArtwork(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let maxEdge: CGFloat = 800
        let longest = max(image.size.width, image.size.height)
        guard longest > maxEdge else { return data }
        let scale = maxEdge / longest
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return rendered.jpegData(compressionQuality: 0.82)
    }

    private static func fileSize(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    /// Blocks the scanning thread until the asset's keys are loaded, with a
    /// deadline so one bad file cannot stall the whole scan.
    private static func loadKeys(_ asset: AVAsset) {
        let semaphore = DispatchSemaphore(value: 0)
        asset.loadValuesAsynchronously(forKeys: ["playable", "readable", "duration", "commonMetadata", "tracks"]) {
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 4)
    }

    private static func readTrack(at url: URL) -> Track? {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])

        // Load before reading. On current SDKs `duration`, `commonMetadata` and
        // `tracks` are empty until the asset has been loaded, so reading them
        // synchronously (the old way) produced a filename title, no artist, no
        // artwork and no duration. This runs on the scan queue, never on main.
        loadKeys(asset)

        // Opus in an MP4 is readable by nothing in AVFoundation — but it is a
        // file Prism can decode, so it belongs in the library rather than being
        // silently dropped during the scan.
        let opusOnly = (asset.isPlayable || asset.isReadable)
            ? false
            : (MP4Probe.read(contentsOf: url)?.codecs.contains("Opus") ?? false)
        guard asset.isPlayable || asset.isReadable || opusOnly else { return nil }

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

        var title: String? = value(.commonKeyTitle)
        // Mutable because the FLAC pass below fills in whatever AVFoundation
        // could not read: these three are exactly the fields it drops for FLAC.
        var artist = value(.commonKeyArtist) ?? value(.commonKeyAuthor) ?? ""
        var album = value(.commonKeyAlbumName) ?? ""
        var artworkData = data(.commonKeyArtwork).flatMap(Self.shrinkArtwork)

        var sampleRate: Double = 0
        var bitDepth = 0
        var format = opusOnly ? "Opus" : url.pathExtension.uppercased()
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

        // FLAC carries its own tags and its exact stream parameters, and
        // AVFoundation surfaces neither. This is the only reliable path to a
        // FLAC title, artist, album, cover and true bit depth.
        var replayGainTrack: Double?
        var replayGainAlbum: Double?
        var replayGainTrackPeak: Double?
        if url.pathExtension.lowercased() == "flac", let flac = FlacTags.read(contentsOf: url) {
            replayGainTrack = flac.replayGainTrack
            replayGainAlbum = flac.replayGainAlbum
            replayGainTrackPeak = flac.replayGainTrackPeak
            if title == nil { title = flac.title }
            if artist.isEmpty { artist = flac.artist ?? "" }
            if album.isEmpty { album = flac.album ?? "" }
            if artworkData == nil, let picture = flac.picture {
                artworkData = shrinkArtwork(picture.data)
            }
            if let rate = flac.sampleRate, rate > 0 { sampleRate = rate }
            if let depth = flac.bitDepth, depth > 0 { bitDepth = depth }
            if let exact = flac.duration, exact > 0 { duration = exact }
        }

        var bitrateKbps = 0
        if let track = asset.tracks(withMediaType: .audio).first {
            let rate = track.estimatedDataRate
            if rate.isFinite, rate > 0 { bitrateKbps = Int((rate / 1000).rounded()) }
        }

        guard duration > 0 else { return nil }

        return Track(
            url: url,
            title: title ?? url.deletingPathExtension().lastPathComponent,
            artist: artist,
            album: album,
            duration: duration,
            sampleRate: sampleRate,
            bitDepth: bitDepth,
            bitrateKbps: bitrateKbps,
            format: format,
            artworkData: artworkData,
            sizeBytes: fileSize(at: url),
            replayGainTrack: replayGainTrack,
            replayGainAlbum: replayGainAlbum,
            replayGainTrackPeak: replayGainTrackPeak
        )
    }
}

/// One decode per track, shared by every view that asks for the artwork.
enum ArtworkCache {
    static let shared: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 120
        return cache
    }()
}
