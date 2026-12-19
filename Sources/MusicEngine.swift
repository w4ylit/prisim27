import Foundation
import MediaPlayer
import SwiftUI
import Combine

struct TrackItem: Identifiable, Hashable {
    let id: UInt64
    let title: String
    let artist: String
    let albumTitle: String
    let duration: TimeInterval
    let persistentID: MPMediaEntityPersistentID
    /// The underlying library item, kept so queues can be built and artwork
    /// can be loaded lazily. Equality deliberately ignores it (and everything
    /// except `id`): artwork instances differ per creation, so comparing them
    /// would break lookups like `firstIndex(of:)`.
    let mediaItem: MPMediaItem?

    static func == (lhs: TrackItem, rhs: TrackItem) -> Bool {
        return lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

struct MediaGroup: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let tracks: Array<TrackItem>

    /// Artwork is loaded lazily from the first track (same image the old
    /// eager version stored, just resolved on demand).
    var artworkTrack: TrackItem? { return tracks.first }
}

class MusicEngine: ObservableObject {
    @Published var isAuthorized = false
    @Published var permissionDenied = false
    @Published var isLoadingLibrary = false
    @Published var allTracks = Array<TrackItem>()
    @Published var playlists = Array<MediaGroup>()
    @Published var albums = Array<MediaGroup>()
    @Published var currentTrack: TrackItem?
    @Published var nowPlayingArtwork: UIImage?
    @Published var isPlaying = false
    @Published var currentTime: TimeInterval = 0
    @Published var shuffleMode: MPMusicShuffleMode = .off
    @Published var repeatMode: MPMusicRepeatMode = .none
    @Published var syncedLyrics = Array<LyricLine>()
    @Published var isLoadingLyrics = false
    @Published var activeLyricIndex: Int? = nil
    @Published var playbackErrorMessage: String?
    /// Average color of the current artwork — feeds the tonal/fluid
    /// player backgrounds (extracted off-main, cleared on track change).
    @Published var nowPlayingAverageColor: UIColor?
    /// Dominant artwork colors for the fluid background (empty until the
    /// artwork has been analyzed).
    @Published var nowPlayingPalette = Array<UIColor>()
    /// Tiny (~80pt) copy of the current artwork — the blurred background
    /// renders from this (visually identical after the blur, ~50× cheaper
    /// to raster, which removes the player-open hitch on 4-inch devices).
    @Published var nowPlayingArtworkSmall: UIImage?
    /// Sleep timer: wall-clock deadline, or "stop when this track ends".
    @Published private(set) var sleepTimerEndsAt: Date?
    @Published private(set) var sleepEndOfTrack = false

    private let player = MPMusicPlayerController.systemMusicPlayer
    private var timer: AnyCancellable?

    /// The list of tracks the player is currently navigating (the album,
    /// playlist, or search results a track was started from).
    private var playContext = Array<TrackItem>()
    /// IDs of the queue we last handed to the system player, so we can jump
    /// within an existing queue instead of rebuilding it on every skip.
    private var queuedIDs: Array<UInt64>?
    /// Consecutive observations of an empty system queue, used to avoid
    /// clearing state on a transient nil.
    private var nilNowPlayingTicks = 0

    private var lyricsKey: String?
    private var lyricsFinishedKey: String?

    init() {
        requestAuthorization()
        player.beginGeneratingPlaybackNotifications()
        NotificationCenter.default.addObserver(forName: .MPMusicPlayerControllerNowPlayingItemDidChange, object: player, queue: .main) { [weak self] _ in
            self?.syncSystemNowPlaying()
        }
        NotificationCenter.default.addObserver(forName: .MPMusicPlayerControllerPlaybackStateDidChange, object: player, queue: .main) { [weak self] _ in
            self?.syncSystemNowPlaying()
        }
        timer = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            self?.syncSystemNowPlaying()
        }
    }

    func syncSystemNowPlaying() {
        isPlaying = (player.playbackState == .playing)
        currentTime = player.currentPlaybackTime
        // Sleep timer, end-of-track mode: pause right before the system
        // player would auto-advance to the next song.
        if sleepEndOfTrack, isPlaying, let track = currentTrack, currentTime >= track.duration - 0.5 {
            player.pause()
            isPlaying = false
            sleepEndOfTrack = false
        }
        if let item = player.nowPlayingItem {
            nilNowPlayingTicks = 0
            let id = item.persistentID
            if currentTrack?.id != id {
                // Playback changed outside this app (or for the first time):
                // any queue we built earlier may no longer be the system queue.
                queuedIDs = nil
                let live = makeTrack(item)
                currentTrack = live
                nowPlayingArtwork = nil
                nowPlayingArtworkSmall = nil
                nowPlayingAverageColor = nil
                nowPlayingPalette = []
                syncedLyrics = []
                activeLyricIndex = nil
                // Lyric cache keys belong to the previous track: reset them so
                // a stale "finished" key can't suppress the next fetch, and any
                // in-flight response for the old track is dropped.
                lyricsKey = nil
                lyricsFinishedKey = nil
                isLoadingLyrics = false
                loadNowPlayingArtwork(for: live)
            }
        } else {
            nilNowPlayingTicks += 1
            if nilNowPlayingTicks >= 2, currentTrack != nil {
                // Queue was cleared: drop the now-playing state so the
                // mini-player doesn't show a stale track.
                currentTrack = nil
                nowPlayingArtwork = nil
                nowPlayingArtworkSmall = nil
                nowPlayingAverageColor = nil
                nowPlayingPalette = []
                syncedLyrics = []
                activeLyricIndex = nil
                lyricsKey = nil
                lyricsFinishedKey = nil
                queuedIDs = nil
                playContext = []
            }
        }
        updateLyric()
    }

    func requestAuthorization() {
        MPMediaLibrary.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch status {
                case .authorized:
                    self.isAuthorized = true
                    self.permissionDenied = false
                    self.loadLibrary()
                case .denied, .restricted:
                    // A second requestAuthorization() call would return
                    // immediately without prompting, so point the user at
                    // Settings instead of showing a dead button.
                    self.isAuthorized = false
                    self.permissionDenied = true
                default:
                    self.isAuthorized = false
                    self.permissionDenied = false
                }
            }
        }
    }

    func loadLibrary() {
        guard isAuthorized, !isLoadingLibrary else { return }
        isLoadingLibrary = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let items = MPMediaQuery.songs().items ?? Array<MPMediaItem>()
            var tracks = items.compactMap { self.makeTrack($0) }
            tracks.sort {
                let cmp = $0.title.localizedCaseInsensitiveCompare($1.title)
                if cmp == .orderedSame {
                    return $0.artist.localizedCaseInsensitiveCompare($1.artist) == .orderedAscending
                }
                return cmp == .orderedAscending
            }
            var pGroups = Array<MediaGroup>()
            for col in (MPMediaQuery.playlists().collections ?? Array<MPMediaItemCollection>()) {
                guard let pl = col as? MPMediaPlaylist else { continue }
                let pTracks = pl.items.compactMap { self.makeTrack($0) }
                if !pTracks.isEmpty {
                    pGroups.append(MediaGroup(id: "pl_\(pl.persistentID)", title: pl.name ?? "Playlist", subtitle: "\(pTracks.count) Songs", tracks: pTracks))
                }
            }
            var aGroups = Array<(group: MediaGroup, date: Date)>()
            for col in (MPMediaQuery.albums().collections ?? Array<MPMediaItemCollection>()) {
                guard let rep = col.representativeItem else { continue }
                let aTracks = col.items.compactMap { self.makeTrack($0) }
                if !aTracks.isEmpty {
                    let group = MediaGroup(id: "al_\(rep.albumPersistentID)", title: rep.albumTitle ?? "Album", subtitle: rep.artist ?? "", tracks: aTracks)
                    aGroups.append((group: group, date: rep.dateAdded))
                }
            }
            // "Recently Added" must actually be sorted by date added.
            aGroups.sort { $0.date > $1.date }
            DispatchQueue.main.async {
                self.allTracks = tracks
                self.playlists = pGroups
                self.albums = aGroups.map { $0.group }
                self.isLoadingLibrary = false
                self.syncSystemNowPlaying()
            }
        }
    }

    private func makeTrack(_ item: MPMediaItem) -> TrackItem {
        // No artwork decode here: images are loaded lazily through
        // ArtworkCache when a row/player actually needs them.
        return TrackItem(
            id: item.persistentID,
            title: item.title ?? "Unknown",
            artist: item.artist ?? "Unknown Artist",
            albumTitle: item.albumTitle ?? "",
            duration: max(item.playbackDuration, 1),
            persistentID: item.persistentID,
            mediaItem: item
        )
    }

    private func loadNowPlayingArtwork(for track: TrackItem) {
        guard let item = track.mediaItem else {
            nowPlayingArtwork = nil
            return
        }
        // Tiny copy for the blurred background first — it lands fast and
        // makes the player-open blur pass cheap.
        ArtworkCache.shared.image(for: item, id: track.id, pointSize: 80) { [weak self] small in
            guard let self = self, self.currentTrack?.id == track.id else { return }
            self.nowPlayingArtworkSmall = small
        }
        ArtworkCache.shared.image(for: item, id: track.id, pointSize: 275) { [weak self] image in
            guard let self = self, self.currentTrack?.id == track.id else { return }
            self.nowPlayingArtwork = image
            guard let image = image else {
                self.nowPlayingAverageColor = nil
                return
            }
            // Extract the background color off-main for tonal/fluid styles.
            ArtworkCache.shared.averageColor(for: image, id: track.id) { [weak self] color in
                guard let self = self, self.currentTrack?.id == track.id else { return }
                self.nowPlayingAverageColor = color
            }
            ArtworkCache.shared.paletteColors(for: image, id: track.id) { [weak self] colors in
                guard let self = self, self.currentTrack?.id == track.id else { return }
                self.nowPlayingPalette = colors
            }
        }
    }

    /// Starts playback of `track`, using `context` (e.g. the album or
    /// playlist being browsed) as the queue for subsequent next/previous.
    func play(track: TrackItem, context: Array<TrackItem>? = nil) {
        let ctx: Array<TrackItem>
        if let context = context, !context.isEmpty {
            ctx = context
        } else if playContext.contains(track) {
            ctx = playContext
        } else if !allTracks.isEmpty {
            ctx = allTracks
        } else {
            ctx = [track]
        }

        let queueItems = ctx.compactMap { $0.mediaItem }
        if queueItems.isEmpty {
            // No stored media items (e.g. a reconstructed track): fall back
            // to a one-item query by persistent ID.
            let pred = MPMediaPropertyPredicate(value: track.persistentID, forProperty: MPMediaItemPropertyPersistentID)
            if let items = MPMediaQuery(filterPredicates: Set([pred])).items, !items.isEmpty {
                player.setQueue(with: MPMediaItemCollection(items: items))
                player.nowPlayingItem = items.first
                player.play()
                playContext = [track]
                queuedIDs = [track.id]
                applyStartedState(for: track)
            } else {
                // Don't fake a playing state when the queue couldn't be built.
                playbackErrorMessage = "Couldn't play \"\(track.title)\". It may not be available in your library."
            }
            return
        }

        let ids = ctx.map { $0.id }
        let queueChanged = queuedIDs != ids
        if queueChanged {
            player.setQueue(with: MPMediaItemCollection(items: queueItems))
            queuedIDs = ids
        }
        playContext = ctx
        if let idx = ctx.firstIndex(of: track), idx < queueItems.count {
            let target = queueItems[idx]
            // Skip the expensive nowPlayingItem resolution whenever the
            // queue already lands on the right item: a fresh setQueue
            // starts at item 0, and a re-tap of the current song needs no
            // jump. This is the main tap-to-play latency win.
            let alreadyThere = !queueChanged
                && player.nowPlayingItem?.persistentID == target.persistentID
            if !(queueChanged && idx == 0) && !alreadyThere {
                player.nowPlayingItem = target
            }
        }
        player.play()
        applyStartedState(for: track)
    }

    private func applyStartedState(for track: TrackItem) {
        currentTrack = track
        currentTime = 0
        isPlaying = true
        // Drop the previous track's lyrics from the (closed) lyrics view so
        // the state always matches the current track, and make sure a late
        // in-flight response for the old track is ignored.
        if lyricsKey != "\(track.id)" {
            syncedLyrics = []
            activeLyricIndex = nil
            lyricsKey = nil
            lyricsFinishedKey = nil
            isLoadingLyrics = false
        }
        loadNowPlayingArtwork(for: track)
    }

    func togglePlayPause() {
        if player.playbackState == .playing { player.pause(); isPlaying = false }
        else { player.play(); isPlaying = true }
    }

    func nextTrack() {
        guard !playContext.isEmpty, let cur = currentTrack, let idx = playContext.firstIndex(of: cur) else {
            player.skipToNextItem()
            syncSystemNowPlaying()
            return
        }
        let nextIdx: Int
        if shuffleMode == .songs, playContext.count > 1 {
            var random = Int.random(in: 0..<playContext.count)
            if random == idx { random = (random + 1) % playContext.count }
            nextIdx = random
        } else {
            nextIdx = (idx + 1) % playContext.count
        }
        play(track: playContext[nextIdx], context: playContext)
    }

    func previousTrack() {
        if player.currentPlaybackTime > 3 { seek(to: 0); return }
        guard !playContext.isEmpty, let cur = currentTrack, let idx = playContext.firstIndex(of: cur) else {
            player.skipToPreviousItem()
            syncSystemNowPlaying()
            return
        }
        let prevIdx = (idx - 1 + playContext.count) % playContext.count
        play(track: playContext[prevIdx], context: playContext)
    }

    func seek(to time: TimeInterval) { player.currentPlaybackTime = time; currentTime = time; updateLyric() }

    func setShuffle(_ on: Bool) {
        shuffleMode = on ? .songs : .off
        player.shuffleMode = shuffleMode
    }

    func toggleShuffle() { setShuffle(shuffleMode != .songs) }

    func cycleRepeat() {
        repeatMode = (repeatMode == .none) ? .all : (repeatMode == .all ? .one : .none)
        player.repeatMode = repeatMode
    }

    // MARK: - Queue (read-only view for the queue panel)

    /// The context the player is navigating — shown as "Up Next".
    var queueTracks: Array<TrackItem> { playContext }

    /// Index of the current track inside `queueTracks`, if any.
    var queueCurrentIndex: Int? {
        guard let current = currentTrack else { return nil }
        return playContext.firstIndex(of: current)
    }

    /// Jumps to a row in the queue panel.
    func playFromQueue(at index: Int) {
        guard playContext.indices.contains(index) else { return }
        play(track: playContext[index], context: playContext)
    }

    // MARK: - Sleep timer

    private var sleepWorkItem: DispatchWorkItem?

    /// Pauses playback after `minutes` minutes (wall clock).
    func setSleepTimer(minutes: Int) {
        clearSleepTimer()
        sleepEndOfTrack = false
        let end = Date().addingTimeInterval(TimeInterval(minutes) * 60)
        sleepTimerEndsAt = end
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.sleepTimerEndsAt == end else { return }
            self.player.pause()
            self.isPlaying = false
            self.sleepTimerEndsAt = nil
        }
        sleepWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + TimeInterval(minutes) * 60, execute: work)
    }

    /// Pauses when the current track finishes instead of advancing.
    func setSleepEndOfTrack(_ on: Bool) {
        clearSleepTimer()
        sleepEndOfTrack = on
    }

    func clearSleepTimer() {
        sleepWorkItem?.cancel()
        sleepWorkItem = nil
        sleepTimerEndsAt = nil
        sleepEndOfTrack = false
    }

    var isSleepTimerActive: Bool { sleepTimerEndsAt != nil || sleepEndOfTrack }

    private func updateLyric() {
        let idx = LyricParser.activeIndex(lyrics: syncedLyrics, time: currentTime)
        if activeLyricIndex != idx { activeLyricIndex = idx }
    }

    // MARK: - Lyrics (fetched on demand, only when the lyrics view is opened)

    /// Fetches lyrics for the current track if they haven't been requested
    /// yet. Called when the user actually opens the lyrics view, so no song
    /// metadata leaves the device during normal playback.
    func ensureLyricsForCurrentTrack() {
        guard let track = currentTrack else { return }
        let key = "\(track.id)"
        guard lyricsFinishedKey != key else { return }
        guard !(lyricsKey == key && isLoadingLyrics) else { return }
        fetchLyrics(for: track)
    }

    private func fetchLyrics(for track: TrackItem) {
        let key = "\(track.id)"
        lyricsKey = key
        isLoadingLyrics = true
        syncedLyrics = Array<LyricLine>()
        activeLyricIndex = nil

        // 1) Lyrics embedded in the file's own metadata (on-device, no
        //    network). LRC-style timestamps when present, plain text otherwise.
        if let embedded = track.mediaItem?.lyrics?.trimmingCharacters(in: .whitespacesAndNewlines),
           !embedded.isEmpty {
            let parsedTimed = LyricParser.parseLRC(embedded)
            if !parsedTimed.isEmpty {
                syncedLyrics = parsedTimed
                isLoadingLyrics = false
                lyricsFinishedKey = key
                return
            }
            let parsedPlain = LyricParser.plainLines(embedded)
            if !parsedPlain.isEmpty {
                syncedLyrics = parsedPlain
                isLoadingLyrics = false
                lyricsFinishedKey = key
                return
            }
        }

        // 2) Fall back to lrclib.
        let clean = LyricParser.cleanedTitle(track.title)
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = "lrclib.net"
        comps.path = "/api/get"
        var queryItems = [
            URLQueryItem(name: "track_name", value: clean),
            URLQueryItem(name: "artist_name", value: track.artist),
            URLQueryItem(name: "duration", value: String(Int(track.duration.rounded()))),
        ]
        if !track.albumTitle.isEmpty {
            queryItems.append(URLQueryItem(name: "album_name", value: track.albumTitle))
        }
        comps.queryItems = queryItems
        guard let url = comps.url else {
            isLoadingLyrics = false
            lyricsFinishedKey = key
            return
        }

        var req = URLRequest(url: url)
        req.setValue("Prism27/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 12
        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self = self, self.lyricsKey == key else { return }

                var plainFallback: String? = nil
                let getOK = (error == nil)
                    && (response as? HTTPURLResponse).map { (200...299).contains($0.statusCode) } == true
                if getOK, let data = data,
                   let record = try? JSONSerialization.jsonObject(with: data) as? Dictionary<String, Any> {
                    plainFallback = record["plainLyrics"] as? String
                    if let lrc = record["syncedLyrics"] as? String {
                        let parsed = LyricParser.parseLRC(lrc)
                        if !parsed.isEmpty {
                            self.syncedLyrics = parsed
                            self.isLoadingLyrics = false
                            self.lyricsFinishedKey = key
                            return
                        }
                    }
                }
                // Fall back to the search endpoint, preferring exact matches.
                self.searchLyrics(clean: clean, track: track, key: key, plainFallback: plainFallback)
            }
        }.resume()
    }

    private func searchLyrics(clean: String, track: TrackItem, key: String, plainFallback: String?) {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = "lrclib.net"
        comps.path = "/api/search"
        comps.queryItems = [URLQueryItem(name: "q", value: "\(clean) \(track.artist)")]
        guard let url = comps.url else {
            applyPlainLyrics(plainFallback)
            isLoadingLyrics = false
            lyricsFinishedKey = key
            return
        }

        var req = URLRequest(url: url)
        req.setValue("Prism27/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 12
        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self = self, self.lyricsKey == key else { return }

                let searchOK = (error == nil)
                    && (response as? HTTPURLResponse).map { (200...299).contains($0.statusCode) } == true
                if searchOK, let data = data,
                   let list = try? JSONSerialization.jsonObject(with: data) as? Array<Dictionary<String, Any>> {
                    if let best = self.bestSearchMatch(list, track: track) {
                        if let lrc = best["syncedLyrics"] as? String {
                            let parsed = LyricParser.parseLRC(lrc)
                            if !parsed.isEmpty {
                                self.syncedLyrics = parsed
                                self.isLoadingLyrics = false
                                self.lyricsFinishedKey = key
                                return
                            }
                        }
                        if let plain = best["plainLyrics"] as? String, !plain.isEmpty {
                            self.syncedLyrics = LyricParser.plainLines(plain)
                            self.isLoadingLyrics = false
                            self.lyricsFinishedKey = key
                            return
                        }
                    }
                    // Definitive answer: nothing usable exists.
                    self.applyPlainLyrics(plainFallback)
                    self.isLoadingLyrics = false
                    self.lyricsFinishedKey = key
                    return
                }

                // Request failed: keep whatever plain lyrics we already have,
                // and leave the key unfinished so a later open can retry.
                if self.applyPlainLyrics(plainFallback) {
                    self.lyricsFinishedKey = key
                }
                self.isLoadingLyrics = false
            }
        }.resume()
    }

    /// Picks the search result most likely to be the right song: prefer
    /// artist + duration matches over the first hit.
    private func bestSearchMatch(_ list: Array<Dictionary<String, Any>>, track: TrackItem) -> Dictionary<String, Any>? {
        let withSynced = list.filter { (($0["syncedLyrics"] as? String) ?? "").isEmpty == false }
        guard !withSynced.isEmpty else { return nil }
        let artist = track.artist.lowercased()
        let duration = track.duration

        func artistMatches(_ d: Dictionary<String, Any>) -> Bool {
            let a = ((d["artistName"] as? String) ?? "").lowercased()
            return !a.isEmpty && (a.contains(artist) || artist.contains(a))
        }
        func durationMatches(_ d: Dictionary<String, Any>) -> Bool {
            let raw: Double?
            if let d = d["duration"] as? Double { raw = d }
            else if let i = d["duration"] as? Int { raw = Double(i) }
            else { raw = nil }
            guard let value = raw else { return false }
            return abs(value - duration) <= 4
        }
        return withSynced.first { artistMatches($0) && durationMatches($0) }
            ?? withSynced.first { artistMatches($0) }
            ?? withSynced.first { durationMatches($0) }
            ?? withSynced.first
    }

    @discardableResult
    private func applyPlainLyrics(_ plain: String?) -> Bool {
        guard let plain = plain, !plain.isEmpty else { return false }
        syncedLyrics = LyricParser.plainLines(plain)
        return true
    }
}
