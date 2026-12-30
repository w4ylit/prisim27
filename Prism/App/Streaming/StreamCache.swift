import QuartzCore
import CryptoKit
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
    /// Mixed: the address each streamed song plays from, and the copy saved from that address.
    /// Keeping them means a save never resolves the song a second time while it plays.
    private var streamedTracks: [String: Track] = [:]
    private var savedStreams: [String: URL] = [:]
    /// Bumped whenever a cover arrives for a row that was drawn without one. The queue and
    /// the player's cover are built from placeholders, and a placeholder has no artwork
    /// until this fetches it.
    @Published private(set) var artworkRevision = 0
    @Published private(set) var lastError: String?

    static let shared = StreamCache()

    private let folder: URL
    /// Add-on manifests already read, so a track does not cost a manifest request each time.
    private var addonManifests: [String: AddonClient.Manifest] = [:]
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
    nonisolated func placeholder(for remote: RemoteTrack) -> Track {
        Track(
            url: URL(string: "prism-pending://track/\(remote.id)") ?? URL(fileURLWithPath: "/prism-pending"),
            title: remote.title,
            artist: SubtitleCredit.names(in: remote.artist),
            album: remote.album,
            duration: remote.duration,
            sampleRate: 44_100,
            bitDepth: 0,
            bitrateKbps: 0,
            format: "AAC",
            artworkData: nil,
            sizeBytes: 0,
            albumID: remote.albumID,
            artistID: remote.artistID,
            artistLinks: remote.artistLinks,
            videoID: remote.id
        )
    }

    /// The key `Track.artwork` looks under, for a track that has not been downloaded: the
    /// placeholder's URL path. Keeping it in one function means the fetch and the lookup
    /// cannot drift apart.
    /// Pure string logic, so it is `nonisolated`: the tests call it without the main actor.
    nonisolated static func placeholderArtworkKey(for videoID: String) -> String {
        // Taken from the same URL the placeholder track is built with, so the key is the
        // track's own `id` (its URL path) by construction. A hand-written "/track/" prefix
        // never matched the path "/<id>", and the queue's covers were never found.
        URL(string: "prism-pending://track/\(videoID)")?.path ?? "/" + videoID
    }

    /// Downloads the covers for a list of catalogue rows — a queue, an album, a playlist —
    /// into the same cache `Track.artwork` reads. Without this every row that had not been
    /// played yet was a grey square, and the player's cover was the app's placeholder rather
    /// than the record's sleeve.
    ///
    /// Fire and forget on purpose: nothing waits for a cover.
    /// A whole queue, in its order: the first song is the first place in the cache's priority list.
    func prefetchArtwork(for remotes: [RemoteTrack]) {
        let first = CoverPriority.reserve(remotes.count)
        for (offset, remote) in remotes.enumerated() {
            prefetchArtwork(for: remote, order: first + offset)
        }
    }

    func prefetchArtwork(for remote: RemoteTrack, order: Int? = nil) {
        let key = StreamCache.placeholderArtworkKey(for: remote.id)
        let slot = order ?? CoverPriority.reserve(1)
        if ArtworkCache.shared.object(forKey: key as NSString) != nil {
            // Already on screen, so nothing is downloaded. Its cover still has to stay on disk while it is queued.
            Task {
                guard let url = await ArtworkSource.current.coverURL(for: remote) else { return }
                CoverPriority.queue(ArtworkSquare.cacheKey(for: url), order: slot)
            }
            return
        }
        guard !artworkInFlight.contains(key) else { return }
        artworkInFlight.insert(key)

        Task {
            defer { artworkInFlight.remove(key) }
            guard let url = await ArtworkSource.current.coverURL(for: remote) else { return }
            CoverPriority.queue(ArtworkSquare.cacheKey(for: url), order: slot)
            guard let data = await ArtworkSquare.fetch(url, role: .queued),
                  let image = UIImage(data: data)
            else { return }
            ArtworkCache.shared.setObject(image, forKey: key as NSString)
            artworkRevision += 1
        }
    }

    private var artworkInFlight: Set<String> = []

    /// Posted when the artwork source or quality changes. The player listens, and re-reads the
    /// covers of what is playing and what is next.
    nonisolated static let artworkSettingChanged = Notification.Name("prism.artworkSettingChanged")

    /// The two settings as one string. Anything that caches a picture's derived values (palette,
    /// luminance) keys them with this, so a changed setting is a new key, not a stale colour.
    nonisolated static var settingsStamp: String {
        ArtworkSource.current.rawValue + "|" + ArtworkQuality.current.rawValue
    }

    /// The cache key for a track's derived artwork values under the current settings.
    nonisolated static func artworkKey(_ id: String) -> String {
        id + "|" + settingsStamp
    }

    /// Called when the artwork source changes: covers already downloaded came from the other
    /// source, so they are dropped and fetched again the next time they are shown.
    func artworkSourceChanged() {
        artworkMemory.removeAll()
        ArtworkCache.shared.removeAllObjects()
        artworkRevision += 1
        NotificationCenter.default.post(name: Self.artworkSettingChanged, object: nil)
    }

    /// The cover a streamed song should show under the current settings. Falls back to the other
    /// source when the chosen one has no picture for it. Nil for a song that has no streamed cover.
    func currentArtwork(for track: Track) async -> Data? {
        let youTube = await TopicArtwork.url(title: track.title, artist: track.artist, fallback: track.youTubeArtwork)
        let jioSaavn = track.jioSaavnArtwork
        let url = ArtworkSource.current == .youTube ? (youTube ?? jioSaavn) : (jioSaavn ?? youTube)
        guard let url else { return nil }
        return await ArtworkSquare.fetch(url)
    }

    /// `choosing` is true for the one resolution a person started — the row they pressed. Only
    /// there is a popup allowed: a prefetch or a queue fill happening in the background must
    /// never put a question on the screen.
    func track(for remote: RemoteTrack, choosing: Bool = false, forceDownload: Bool = false) async -> Track? {
        guard var track = await resolveTrack(for: remote, choosing: choosing, forceDownload: forceDownload) else { return nil }
        // Every song carries the YouTube Music id it was picked by, whichever source it came from.
        // Likes and dislikes are sent to the account by that id, so a JioSaavn or add-on song needs it too.
        if track.videoID == nil { track.videoID = remote.id }
        return track
    }

    private func resolveTrack(for remote: RemoteTrack, choosing: Bool, forceDownload: Bool) async -> Track? {
        let started = Date()
        defer { Trace.mark("track \(Int(Date().timeIntervalSince(started) * 1000)) ms \(remote.title.prefix(18))") }
        // A song saved in Mixed plays from its file, with the EQ and ReplayGain that a file has.
        if !forceDownload, let saved = savedStreams[remote.id], FileManager.default.fileExists(atPath: saved.path),
           var copy = streamedTracks[remote.id] {
            copy.url = saved
            copy.streamHeaders = nil
            copy.streamKey = nil
            return copy
        }
        // Streaming and Mixed: the song plays from its network address and nothing is saved first.
        // A song with no address falls through to the download below.
        if !forceDownload, DevOptions.shared.songSource != .download, let streamed = await streamTrack(for: remote) {
            return streamed
        }
        if choosing {
            let options = await SourceMatcher.choices(for: remote)
            if options.count > 1,
               let picked = await CandidateChooser.shared.ask(track: remote, options: options),
               let track = await track(for: picked, remoteArtwork: remote.artworkURL) {
                return track
            }
        }
        // The listener's add-ons come first, in the order they were added. Data saver skips them.
        if !ProviderPrefs.shared.dataSaverOn, let track = await addonTrack(for: remote) { return track }
        // Then JioSaavn: it is faster, gives a better bitrate, and is where most
        // of the catalogue lives.
        if let song = await SourceMatcher.bestMatch(for: remote) {
            if let track = await track(for: song, remoteArtwork: remote.artworkURL) { return track }
        }
        // Not there, or there but unplayable. YouTube Music is the last resort.
        Trace.mark("yt fallback: \(remote.title.prefix(22))")
        return await youTubeTrack(for: remote)
    }

    /// The song's audio as a network address, for the streaming player. The sources are tried in
    /// the order the download path uses: the add-ons, then JioSaavn, then YouTube Music. The first
    /// address that answers is used. nil when none does, and the caller downloads instead.
    func streamTrack(for remote: RemoteTrack) async -> Track? {
        // A user-uploaded video: its own address, its uploader as the artist, and no album.
        if remote.isVideo { return await videoStreamTrack(for: remote) }
        if ProviderPrefs.shared.fasterLoadingOn {
            let raced = await firstStreamTrack(for: remote)
            if let raced { streamedTracks[remote.id] = raced }
            return raced
        }
        let found: Track?
        var step = Date()
        func lap(_ name: String, _ hit: Bool) {
            Trace.mark("stream \(name) \(hit ? "hit" : "miss") \(Int(Date().timeIntervalSince(step) * 1000)) ms \(remote.title.prefix(18))")
            step = Date()
        }
        // BitChord's resolver first: its address is ready in about half a second. The add-ons and the JioSaavn
        // search are asked only when it gives nothing, as they used to be asked first.
        if let track = await bitChordStreamTrack(for: remote) {
            lap("bitchord", true)
            found = track
        } else if let track = await addonStreamTrack(for: remote) {
            lap("addon", true)
            found = track
        } else {
            lap("addon", false)
            if let track = await saavnStreamTrack(for: remote) {
                lap("saavn", true)
                found = track
            } else {
                lap("saavn", false)
                found = await youTubeStreamTrack(for: remote, includeBitChord: false)
                lap("youtube", found != nil)
            }
        }
        if let found { streamedTracks[remote.id] = found }
        return found
    }

    /// Mixed: saves a streamed song in the background, from the address it already plays from. The
    /// song is not searched for or resolved again, so this is one download, off the main thread.
    /// A source that streams in segments (HLS) has no single file to save, so it is skipped.
    /// The disk the streamed copies may use, in bytes. The copies are a cache in Library/Caches, and the
    /// owner's downloads are in Documents/Prism, so trimming here never removes a kept song. 256 MB, the
    /// owner's size for songs (the covers and metadata have their own 256 MB in URLCache, see PrismApp).
    static let streamCacheLimit: Int64 = 256 * 1024 * 1024

    /// Removes the oldest streamed copies until the folder is under `streamCacheLimit`. The file just saved
    /// is kept, so a song that has just been saved is never the one removed.
    private func trimStreamCache(keeping protected: URL) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) else { return }
        let entries: [(url: URL, date: Date, size: Int64)] = files.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return (url, values.contentModificationDate ?? .distantPast, Int64(values.fileSize ?? 0))
        }
        var total = entries.reduce(Int64(0)) { $0 + $1.size }
        // Close to the limit (90%) starts the trim; it stops at 80%, so it does not run on every save.
        guard total > Self.streamCacheLimit / 10 * 9 else { return }
        let target = Self.streamCacheLimit / 10 * 8
        for entry in entries.sorted(by: { $0.date < $1.date }) where total > target {
            guard entry.url != protected else { continue }
            try? fm.removeItem(at: entry.url)
            total -= entry.size
            savedStreams = savedStreams.filter { $0.value != entry.url }
            Trace.mark("stream cache: removed \(entry.url.lastPathComponent) to stay under the limit")
        }
    }

    /// Deletes every streamed copy and forgets them. Called on sign-out: the addresses were minted for the
    /// account that signed out. Downloads are not touched; they live in Documents/Prism.
    func clearCachedStreams() {
        savedStreams.removeAll()
        streamedTracks.removeAll()
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Trace.mark("stream cache: cleared on sign-out")
    }

    func saveStreamedCopy(for remote: RemoteTrack) async {
        guard let streamed = streamedTracks[remote.id], savedStreams[remote.id] == nil else { return }
        let address = streamed.url
        guard !address.absoluteString.lowercased().contains(".m3u8") else { return }
        let ext = streamed.format.lowercased()
        guard ["m4a", "mp3", "flac", "aac", "mp4", "wav"].contains(ext) else { return }

        var request = URLRequest(url: address)
        request.setValue(AddonClient.userAgent, forHTTPHeaderField: "User-Agent")
        for (name, value) in streamed.streamHeaders ?? [:] {
            request.setValue(value, forHTTPHeaderField: name)
        }
        do {
            let (temporary, response) = try await URLSession.shared.download(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            guard status == 200 else {
                Trace.mark("stream save refused \(status) for \(remote.title.prefix(18))")
                return
            }
            let file = folder.appendingPathComponent("stream-\(remote.id).\(ext)")
            try? FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: temporary, to: file)
            savedStreams[remote.id] = file
            trimStreamCache(keeping: file)
            Trace.mark("stream saved \(remote.title.prefix(18))")
        } catch {
            Trace.mark("stream save failed: \(error.localizedDescription.prefix(40))")
        }
    }

    /// An add-on's address, for the streamed song. DASH is not played, as in the download path.
    /// Asks every source for the song at once and returns the one with the highest bitrate. nil when
    /// none answers. A source that is switched off is not asked.
    func highestStreamTrack(for remote: RemoteTrack) async -> Track? {
        async let addon = addonStreamTrack(for: remote)
        async let saavn = saavnStreamTrack(for: remote)
        async let youtube = youTubeStreamTrack(for: remote)
        let answers = [await addon, await saavn, await youtube].compactMap { $0 }
        return answers.max { $0.bitrateKbps < $1.bitrateKbps }
    }

    /// Asks the add-ons, JioSaavn and YouTube Music at once, and returns the first address that
    /// answers. The sources that are switched off return nil without a request. The others finish
    /// in the background and their answers are dropped.
    private func firstStreamTrack(for remote: RemoteTrack) async -> Track? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Track?, Never>) in
            let gate = FirstAnswer(continuation, sources: 3)
            Task { gate.offer(await self.addonStreamTrack(for: remote)) }
            Task { gate.offer(await self.saavnStreamTrack(for: remote)) }
            Task { gate.offer(await self.youTubeStreamTrack(for: remote)) }
        }
    }

    private func addonStreamTrack(for remote: RemoteTrack) async -> Track? {
        let addons = await MainActor.run { AddonStore.shared.addons }
        for addon in addons {
            guard ProviderPrefs.shared.isAddonOn(addon.base) else { continue }
            do {
                let manifest: AddonClient.Manifest
                if let known = addonManifests[addon.base] {
                    manifest = known
                } else {
                    manifest = try await AddonClient.manifest(addon.base)
                    addonManifests[addon.base] = manifest
                }
                let artist = SubtitleCredit.names(in: remote.artist)
                let query = [remote.title, artist].filter { !$0.isEmpty }.joined(separator: " ")
                let rows = try await AddonClient.search(addon.base, query: query, title: remote.title, artist: artist, defaults: manifest.defaults)
                guard let row = AddonClient.bestRow(rows, for: remote) else { continue }
                let stream = try await AddonClient.stream(addon.base, id: row.id, defaults: manifest.defaults)
                if case .dash? = stream.transport { continue }
                guard await addressAnswers(stream.url, userAgent: AddonClient.userAgent) else { continue }
                var track = Track(
                    url: stream.url,
                    title: remote.title,
                    artist: remote.artist,
                    album: remote.album,
                    duration: remote.duration,
                    sampleRate: Double(stream.sampleRate ?? 44_100),
                    bitDepth: stream.bitDepth ?? 0,
                    bitrateKbps: 0,
                    format: stream.format.uppercased(),
                    artworkData: nil,
                    sizeBytes: 0,
                    albumID: remote.albumID,
                    artistID: remote.artistID,
                    artistLinks: remote.artistLinks,
                    videoID: remote.id,
                    youTubeArtwork: remote.artworkURL
                )
                track.streamHeaders = ["User-Agent": AddonClient.userAgent]
                track.streamKey = "stream:addon:\(addon.base)|\(row.id)"
                coverLater(for: track, remoteID: remote.id) { await ArtworkSource.current.coverURL(for: remote) }
                return track
            } catch {
                forgetManifest(after: error, base: addon.base)
                Trace.mark("stream addon refused: \(error.localizedDescription.prefix(50))")
            }
        }
        return nil
    }

    /// JioSaavn's address, for the streamed song. The match is the one the download path uses.
    private func saavnStreamTrack(for remote: RemoteTrack) async -> Track? {
        guard let song = await SourceMatcher.bestMatch(for: remote) else { return nil }
        guard let stream = try? await JioSaavn.streamURL(for: song) else { return nil }
        guard await addressAnswers(stream.url, userAgent: nil) else { return nil }
        let cover = ArtworkSource.current == .youTube
            ? (remote.artworkURL ?? song.artworkURL)
            : (song.artworkURL ?? remote.artworkURL)
        var track = Track(
            url: stream.url,
            title: song.title,
            artist: song.artist,
            album: song.album,
            duration: song.duration,
            sampleRate: 44_100,
            bitDepth: 0,
            bitrateKbps: bitrateFor(song.id, stream.kbps),
            format: "AAC",
            artworkData: nil,
            sizeBytes: 0,
            youTubeArtwork: remote.artworkURL,
            jioSaavnArtwork: song.artworkURL
        )
        track.streamKey = "stream:saavn:\(song.id)"
        coverLater(for: track, remoteID: remote.id) { cover }
        return track
    }

    /// A YouTube video, played as a song. BitChord's resolver first, then SwiftyTube; the `YouTubeAudio` path
    /// is the fallback. The artist is the uploader and the album is blank, whichever path answers.
    private func videoStreamTrack(for remote: RemoteTrack) async -> Track? {
        if let track = await bitChordStreamTrack(for: remote, album: "") { return track }
        if let address = await VideoPlayback.address(videoID: remote.id),
           await addressAnswers(address.format.url, userAgent: address.format.userAgent) {
            return await youTubeTrack(from: address.format, for: remote, artist: address.author, album: "")
        }
        return await youTubeAudioStreamTrack(for: remote, album: "")
    }

    /// YouTube Music's address. The client that minted it is asked again, once, if its address is
    /// refused, as the download path does: a refused address is not played by the streaming
    /// player either.
    private func youTubeStreamTrack(for remote: RemoteTrack, album: String? = nil, includeBitChord: Bool = true) async -> Track? {
        // BitChord's resolver first (with its cipher tier), unless the caller has already asked it; then
        // SwiftyTube behind its Dev switch, then the `YouTubeAudio` path.
        if includeBitChord, let track = await bitChordStreamTrack(for: remote, album: album) {
            return track
        }
        if let swifty = await SwiftyTubeAudio.format(videoID: remote.id),
           await addressAnswers(swifty.url, userAgent: swifty.userAgent) {
            return await youTubeTrack(from: swifty, for: remote, album: album)
        }
        return await youTubeAudioStreamTrack(for: remote, album: album)
    }

    /// The `YouTubeAudio` path, as it was before SwiftyTube.
    private func youTubeAudioStreamTrack(for remote: RemoteTrack, album: String? = nil) async -> Track? {
        var after: String?
        for _ in 0..<2 {
            guard let format = try? await YouTubeAudio.audioURL(videoID: remote.id, after: after) else {
                Trace.mark("stream: no address for \(remote.title.prefix(18))")
                return nil
            }
            // An HLS manifest is not checked here: the player reads it, and a bad one fails there.
            let usable = format.mimeType == YouTubeAudio.hlsMimeType
                ? true
                : await addressAnswers(format.url, userAgent: format.userAgent)
            if usable {
                return await youTubeTrack(from: format, for: remote, album: album)
            }
            Trace.mark("stream: \(format.client) address refused for \(remote.title.prefix(18))")
            after = format.client
        }
        return nil
    }

    /// Asks for the first bytes of an address, the way the player will. Only a 200 or a 206 counts.
    private func addressAnswers(_ url: URL, userAgent: String?) async -> Bool {
        var request = URLRequest(url: url)
        request.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        if let userAgent { request.setValue(userAgent, forHTTPHeaderField: "User-Agent") }
        request.timeoutInterval = 10
        let began = CACurrentMediaTime()
        let host = url.host ?? "?"
        func ms() -> Int { Int((CACurrentMediaTime() - began) * 1000) }
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else {
            Trace.mark("probe failed after \(ms()) ms \(host)")
            return false
        }
        Trace.mark("probe \(http.statusCode) in \(ms()) ms \(host)")
        return http.statusCode == 200 || http.statusCode == 206
    }

    /// BitChord's address as a track. The resolver has already proven the address serves bytes, so it is
    /// not probed again here; that second round trip used to sit in front of every song.
    private func bitChordStreamTrack(for remote: RemoteTrack, album: String? = nil) async -> Track? {
        guard let bit = await BitChordYouTube.format(videoID: remote.id) else { return nil }
        let track = await youTubeTrack(from: bit, for: remote, album: album)
        SongLoadLog.answered(videoID: remote.id, source: "BitChord \(bit.client)")
        return track
    }

    /// A streamed song's cover, fetched after the song has started. The song does not wait for it. The cover
    /// is stored where the song reads it (its own id) and under the queue's key, and the player is told to redraw.
    private func coverLater(for track: Track, remoteID: String, cover: @escaping () async -> URL?) {
        let trackKey = track.id as NSString
        let queueKey = StreamCache.placeholderArtworkKey(for: remoteID) as NSString
        if ArtworkCache.shared.object(forKey: trackKey) != nil { return }
        if let known = ArtworkCache.shared.object(forKey: queueKey) {
            ArtworkCache.shared.setObject(known, forKey: trackKey)
            artworkRevision += 1
            return
        }
        let began = CACurrentMediaTime()
        Task {
            guard let url = await cover(),
                  let data = await ArtworkSquare.fetch(url, role: .visible),
                  let image = UIImage(data: data)
            else { return }
            Trace.mark("cover \(track.title.prefix(18)) in \(Int((CACurrentMediaTime() - began) * 1000)) ms")
            ArtworkCache.shared.setObject(image, forKey: trackKey)
            ArtworkCache.shared.setObject(image, forKey: queueKey)
            artworkRevision += 1
            PlayerSignal.shared.bump()
        }
    }

    private func youTubeTrack(from format: YouTubeAudio.Format, for remote: RemoteTrack, artist: String? = nil, album: String? = nil) async -> Track {
        SongLoadLog.answered(videoID: remote.id, source: "YouTube \(format.client)")
        var track = Track(
            url: format.url,
            title: remote.title,
            artist: artist ?? remote.artist,
            album: album ?? remote.album,
            duration: remote.duration,
            sampleRate: 44_100,
            bitDepth: 0,
            bitrateKbps: bitrateFor(remote.id, format.bitrateKbps),
            format: "M4A",
            artworkData: nil,
            sizeBytes: 0,
            albumID: remote.albumID,
            artistID: remote.artistID,
            artistLinks: remote.artistLinks,
            videoID: remote.id,
            youTubeArtwork: remote.artworkURL
        )
        track.streamHeaders = ["User-Agent": format.userAgent]
        track.streamKey = "stream:\(remote.id)"
        coverLater(for: track, remoteID: remote.id) { await ArtworkSource.current.coverURL(for: remote) }
        lastError = nil
        return track
    }

    /// Removes a song's saved copy from the cache. The library's downloads are kept elsewhere and
    /// are not touched. Mixed mode calls this once a streamed song has ended.
    func discardCachedAudio(for remote: RemoteTrack) {
        streamedTracks[remote.id] = nil
        if let saved = savedStreams.removeValue(forKey: remote.id) {
            try? FileManager.default.removeItem(at: saved)
        }
        let base = folder.appendingPathComponent("yt-\(remote.id)")
        for ext in ["m4a", "aac"] {
            try? FileManager.default.removeItem(at: base.appendingPathExtension(ext))
        }
    }

    /// Asks every saved add-on for its manifest again and replaces the copy kept here, so a changed
    /// add-on (a new name, a new default) is picked up without relaunching. Returns the state of each
    /// one by address: "Ready", or the reason it did not answer.
    func refreshAddonManifests() async -> [String: String] {
        let addons = AddonStore.shared.addons
        var states: [String: String] = [:]
        for addon in addons {
            do {
                let manifest = try await AddonClient.manifest(addon.base)
                addonManifests[addon.base] = manifest
                AddonStore.shared.rename(addon.base, to: manifest.displayName)
                states[addon.base] = "Ready"
            } catch {
                addonManifests[addon.base] = nil
                states[addon.base] = error.localizedDescription
                Trace.mark("addon refresh \(AddonClient.redact(addon.base)) failed")
            }
        }
        return states
    }

    /// Reads each saved add-on's manifest at launch, so the first track does not pay for a cold
    /// add-on server (a fresh open waited for the manifest, then the search, then the download).
    func warmAddons() {
        // Data saver: the add-ons are not asked, so there is nothing to warm.
        guard !ProviderPrefs.shared.dataSaverOn else { return }
        Task {
            let addons = await MainActor.run { AddonStore.shared.addons }
            for addon in addons where addonManifests[addon.base] == nil {
                let started = Date()
                do {
                    let manifest = try await AddonClient.manifest(addon.base)
                    addonManifests[addon.base] = manifest
                    Trace.mark("addon warm \(AddonClient.redact(addon.base)) \(Int(Date().timeIntervalSince(started) * 1000)) ms")
                } catch {
                    // Usually the network is not up yet at launch. Warming runs again when it is.
                    Trace.mark("addon warm \(AddonClient.redact(addon.base)) failed: \(error.localizedDescription.prefix(40))")
                }
            }
        }
    }

    /// A 401 or 403 means the add-on's settings (a key or a token) changed after its manifest was
    /// read. The copy is dropped, so the next ask reads it again, the same as Refresh all does.
    private func forgetManifest(after error: Error, base: String) {
        if let failure = error as? AddonClient.Failure, case .http(let code) = failure, code == 401 || code == 403 {
            addonManifests[base] = nil
            Trace.mark("addon manifest dropped after HTTP \(code)")
        }
    }

    /// The listener's add-ons, asked in the order they were added. Each one is searched for the
    /// track, and the best row is judged with the same score the JioSaavn match uses. A failure
    /// is written to the log and the next add-on is asked.
    private func addonTrack(for remote: RemoteTrack) async -> Track? {
        let addons = await MainActor.run { AddonStore.shared.addons }
        if addons.isEmpty { Trace.mark("addons: none saved") }
        for addon in addons {
            // Switched off on the Providers page: not asked at all.
            guard ProviderPrefs.shared.isAddonOn(addon.base) else { continue }
            let host = AddonClient.redact(addon.base)
            do {
                let manifest: AddonClient.Manifest
                if let known = addonManifests[addon.base] {
                    manifest = known
                } else {
                    manifest = try await AddonClient.manifest(addon.base)
                    addonManifests[addon.base] = manifest
                }
                // The names only: a "Song" or a year in the artist made the add-on search miss.
                let artist = SubtitleCredit.names(in: remote.artist)
                let query = [remote.title, artist].filter { !$0.isEmpty }.joined(separator: " ")
                let searchStarted = Date()
                let rows = try await AddonClient.search(
                    addon.base,
                    query: query,
                    title: remote.title,
                    artist: artist,
                    defaults: manifest.defaults
                )
                Trace.mark("addon \(host) \(rows.count) rows in \(Int(Date().timeIntervalSince(searchStarted) * 1000)) ms for \(remote.title.prefix(18))")
                guard let row = AddonClient.bestRow(rows, for: remote) else { continue }
                let stream = try await AddonClient.stream(addon.base, id: row.id, defaults: manifest.defaults)
                return try await addonAudio(stream, key: "\(addon.base)|\(row.id)", remote: remote)
            } catch {
                forgetManifest(after: error, base: addon.base)
                Trace.mark("addon \(host) refused: \(error.localizedDescription.prefix(50))")
            }
        }
        return nil
    }

    /// The add-on's audio, downloaded once into the cache and played from there. A DASH address is
    /// refused: this app plays audio files and HLS, not adaptive DASH.
    private func addonAudio(_ stream: AddonClient.Stream, key: String, remote: RemoteTrack) async throws -> Track {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let file: URL
        let format: String
        if case .dash? = stream.transport {
            throw AddonClient.Failure.unsupported("DASH audio")
        } else if case .hls? = stream.transport {
            file = folder.appendingPathComponent("addon-\(digest).aac")
            format = "AAC"
            if !FileManager.default.fileExists(atPath: file.path) {
                try await HLSAudio.download(manifest: stream.url, userAgent: AddonClient.userAgent, to: file)
            }
        } else {
            let known = ["flac", "mp3", "m4a", "aac", "mp4", "wav"]
            let guess = [stream.format.lowercased(), stream.url.pathExtension.lowercased()]
                .first { known.contains($0) }
            guard let ext = guess else {
                throw AddonClient.Failure.unsupported("the audio format \(stream.format.isEmpty ? "unknown" : stream.format)")
            }
            file = folder.appendingPathComponent("addon-\(digest).\(ext)")
            format = ext.uppercased()
            if !FileManager.default.fileExists(atPath: file.path) {
                var request = URLRequest(url: stream.url)
                request.setValue(AddonClient.userAgent, forHTTPHeaderField: "User-Agent")
                let (temporary, response) = try await URLSession.shared.download(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 200
                guard status == 200 else { throw AddonClient.Failure.http(status) }
                try? FileManager.default.removeItem(at: file)
                try FileManager.default.moveItem(at: temporary, to: file)
            }
        }

        let artwork = await artworkData(url: remote.artworkURL, key: remote.id)
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
        lastError = nil
        Trace.mark("addon audio \(format) for \(remote.title.prefix(18))")
        return Track(
            url: file,
            title: remote.title,
            artist: remote.artist,
            album: remote.album,
            duration: remote.duration,
            sampleRate: Double(stream.sampleRate ?? 44_100),
            bitDepth: stream.bitDepth ?? 0,
            bitrateKbps: bitrateFor(remote.id, nil),
            format: format,
            artworkData: artwork,
            sizeBytes: size,
            albumID: remote.albumID,
            artistID: remote.artistID,
            artistLinks: remote.artistLinks,
            videoID: remote.id,
            youTubeArtwork: remote.artworkURL
        )
    }

    /// The last resort, and a real one: YouTube Music's own audio.
    private func youTubeTrack(for remote: RemoteTrack) async -> Track? {
        guard !busyIDs.contains(remote.id) else { return nil }
        busyIDs.insert(remote.id)
        defer { busyIDs.remove(remote.id) }

        do {
            // The audio is an MP4 when the plain offer worked, or ADTS AAC when it came from HLS.
            let base = folder.appendingPathComponent("yt-\(remote.id)")
            let mp4 = base.appendingPathExtension("m4a")
            let aac = base.appendingPathExtension("aac")
            let url: URL
            if let existing = [mp4, aac].first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
                url = existing
            } else {
                url = try await fetchAudio(remote: remote, mp4: mp4, aac: aac)
            }

            let cover = await ArtworkSource.current.coverURL(for: remote)
            let artwork = await artworkData(url: cover, key: remote.id)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
            lastError = nil

            return Track(
                url: url,
                title: remote.title,
                artist: remote.artist,
                album: remote.album,
                duration: remote.duration,
                sampleRate: 44_100,
                bitDepth: 0,
                bitrateKbps: bitrateFor(remote.id, nil),
                format: "M4A",
                artworkData: artwork,
                sizeBytes: size,
                albumID: remote.albumID,
                artistID: remote.artistID,
                artistLinks: remote.artistLinks,
                videoID: remote.id,
                youTubeArtwork: remote.artworkURL
            )
        } catch {
            lastError = "Not on JioSaavn, and YouTube Music would not serve it: \(error.localizedDescription)"
            Trace.mark("yt fallback failed: \(error.localizedDescription.prefix(40))")
            return nil
        }
    }

    /// Resolve an address and download it, asking again from the next client if the address is
    /// refused.
    ///
    /// An address YouTube hands out is bound to a session, a client and an address family, and
    /// a CDN that no longer likes any of that answers 403 halfway through a song. The reference
    /// app calls the answer to that a "fresh" address; here it is one more ask, starting from
    /// the client *after* the one that just failed, so the second attempt is a different
    /// question rather than the same one with a new timestamp.
    private func fetchAudio(remote: RemoteTrack, mp4 url: URL, aac: URL) async throws -> URL {
        // BitChord's resolver first, then SwiftyTube behind its switch: the same order as streaming.
        // Before this, a download never asked BitChord at all, which is why its failures never showed.
        // Only MP4 audio is saved here (the file is `.m4a`); anything else goes to the next source.
        let direct = [await BitChordYouTube.format(videoID: remote.id), await SwiftyTubeAudio.format(videoID: remote.id)]
        for candidate in direct.compactMap({ $0 }) where candidate.mimeType.contains("mp4") {
            do {
                var download = URLRequest(url: candidate.url)
                download.setValue(candidate.userAgent, forHTTPHeaderField: "User-Agent")
                let (temporary, response) = try await URLSession.shared.download(for: download)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 200
                guard status == 200 else { throw YouTubeAudioError.http(status) }
                try? FileManager.default.removeItem(at: url)
                try FileManager.default.moveItem(at: temporary, to: url)
                bitrateFor(remote.id, candidate.bitrateKbps)
                Trace.mark("download: \(candidate.client) saved \(remote.id.prefix(8))")
                return url
            } catch {
                Trace.mark("download: \(candidate.client) refused: \(error.localizedDescription.prefix(30))")
                try? FileManager.default.removeItem(at: url)
            }
        }

        var after: String?
        var lastError: Error = YouTubeAudioError.unplayable("no client answered")

        for attempt in 0..<2 {
            let format: YouTubeAudio.Format
            do {
                format = try await YouTubeAudio.audioURL(videoID: remote.id, after: after)
            } catch {
                // Every client refused to name an address: a second round would ask the same
                // clients the same question.
                throw error
            }

            do {
                if format.mimeType == YouTubeAudio.hlsMimeType {
                    try await HLSAudio.download(manifest: format.url, userAgent: format.userAgent, to: aac)
                    return aac
                }
                // The same User-Agent the address was minted under: see `YouTubeAudio.Format`.
                var download = URLRequest(url: format.url)
                download.setValue(format.userAgent, forHTTPHeaderField: "User-Agent")
                // The names of the address's parameters, never their values: enough to tell
                // whether a refused address carried a PO token (`pot`) or a throttle key (`n`).
                let names = (URLComponents(url: format.url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
                    .map(\.name).sorted().joined(separator: ",")
                Trace.mark("yt.audio \(format.client) download params \(names.prefix(200))")
                let (temporary, response) = try await URLSession.shared.download(for: download)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 200
                guard status == 200 else { throw YouTubeAudioError.http(status) }
                try? FileManager.default.removeItem(at: url)
                try FileManager.default.moveItem(at: temporary, to: url)
                bitrateFor(remote.id, format.bitrateKbps)
                return url
            } catch {
                lastError = error
                after = format.client
                Trace.mark("yt.audio \(format.client) refused the download: \(error.localizedDescription.prefix(30))")
                try? FileManager.default.removeItem(at: url)
                try? FileManager.default.removeItem(at: aac)
                if attempt == 1 { break }
            }
        }
        throw lastError
    }

    /// Downloads (once) and returns a `Track` ready for the player.
    /// `remoteArtwork` is the cover YouTube Music gave the row this song was matched to, when
    /// there is one. Both covers are kept on the track, so the player can follow the setting.
    func track(for song: SaavnSong, remoteArtwork: URL? = nil) async -> Track? {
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

            let cover = ArtworkSource.current == .youTube
                ? (remoteArtwork ?? song.artworkURL)
                : (song.artworkURL ?? remoteArtwork)
            let artwork = await artworkData(url: cover, key: song.id)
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
                sizeBytes: size,
                youTubeArtwork: remoteArtwork,
                jioSaavnArtwork: song.artworkURL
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

    private func artworkData(url: URL?, key: String) async -> Data? {
        if let cached = artworkMemory[key] { return cached }
        guard let url, let jpeg = await ArtworkSquare.fetch(url) else { return nil }
        artworkMemory[key] = jpeg
        return jpeg
    }
}

/// Hands the first usable answer to a waiting caller, and nil once every source has said no.
private final class FirstAnswer {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Track?, Never>?
    private var pending: Int

    init(_ continuation: CheckedContinuation<Track?, Never>, sources: Int) {
        self.continuation = continuation
        pending = sources
    }

    func offer(_ track: Track?) {
        lock.lock()
        defer { lock.unlock() }
        pending -= 1
        guard let waiting = continuation else { return }
        if let track {
            continuation = nil
            waiting.resume(returning: track)
        } else if pending == 0 {
            continuation = nil
            waiting.resume(returning: nil)
        }
    }
}
