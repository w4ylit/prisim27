import AVFoundation
import MediaPlayer
import SwiftUI
import Perception

/// The file player: `AVAudioEngine` → 10-band EQ → mixer, so FLAC/ALAC/WAV
/// play at their own sample rate instead of being resampled by the system.
///
/// Gapless: the next file is scheduled on the same node while the current one
/// plays, so an album runs continuously. Position is tracked on a wall clock
/// (playback is real-time) rather than by node sample counts, which stay
/// continuous across scheduled segments and would need a segment table to read.
@Perceptible
final class LocalPlayer {
    enum RepeatMode: String, CaseIterable {
        case off, all, one

        var symbol: String {
            switch self {
            case .off, .all: return "repeat"
            case .one: return "repeat.1"
            }
        }

        var title: String {
            switch self {
            case .off: return "Off"
            case .all: return "All"
            case .one: return "One"
            }
        }
    }

    private(set) var current: Track? { didSet { PlayerSignal.shared.bump() } }
    private(set) var isPlaying = false { didSet { PlayerSignal.shared.bump() } }
    /// Not published: five publishes a second invalidated every view showing the player.
    /// `PlaybackClock` carries the redraw signal for anything that displays time.
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var queue: [Track] = [] { didSet { PlayerSignal.shared.bump() } }
    private(set) var queueIndex = 0 { didSet { PlayerSignal.shared.bump() } }
    private(set) var palette: [Color] = [] { didSet { PlayerSignal.shared.bump() } }
    /// Lyrics for the current track: embedded tags first, then a sidecar .lrc.
    private(set) var lyrics: LyricsDocument? { didSet { PlayerSignal.shared.bump() } }
    /// ReplayGain: apply the gain written in the tags. Off by default, because
    /// it changes the level the mastering engineer chose.
    /// Bit-perfect: no EQ, no ReplayGain, nothing between the file and the
    /// output. Crest models this as a mode with a list of blockers, because a
    /// mode that silently leaves the EQ on is worse than no mode at all.
    var bitPerfectMode = false {
        didSet {
            defaults.set(bitPerfectMode, forKey: Keys.bitPerfect)
            applyEqualizer()
        }
    }
    /// Fade on pause rather than cutting the waveform. A hard stop leaves a
    /// step in the signal, which the ear hears as a click.
    var fadeOnPause = true {
        didSet { defaults.set(fadeOnPause, forKey: Keys.fadeOnPause) }
    }
    var replayGainEnabled = true {
        didSet {
            defaults.set(replayGainEnabled, forKey: Keys.replayGain)
            applyEqualizer()
        }
    }
    var shuffle = false {
        didSet { if shuffle != oldValue { applyShuffle() } }
    }
    var repeatMode: RepeatMode = .off
    var equalizerPresetID = "flat" { didSet { applyEqualizer() } }
    /// Whether a track with no embedded or sidecar lyrics may ask LRCLIB.
    var onlineLyricsEnabled: Bool = true {
        didSet {
            defaults.set(onlineLyricsEnabled, forKey: Keys.onlineLyrics)
            if onlineLyricsEnabled, lyrics == nil, let track = current {
                loadLyrics(for: track)
            }
        }
    }

    /// Why the last load failed, if it did. Shown in the player and Settings:
    /// a silent failure is the worst thing a player can do.
    private(set) var lastError: String?
    /// True between "the user picked a remote track" and "there is audio".
    /// Resolving a JioSaavn stream means a match, a URL and a download; the
    /// player is shown for that whole time, with the metadata that is already
    /// known, rather than staying invisible until the first sound.
    private(set) var isPreparing = false
    /// Set while a quality upgrade replays the same song, so it is not logged as a new tap.
    private var upgrading = false

    /// Installed by the streaming layer. Turns a *name* the queue is holding into
    /// a file the engine can play. This is what lets the queue contain what
    /// YouTube Music chose before its audio exists.
    var resolvePending: ((Track, @escaping (Track?) -> Void) -> Void)?

    /// A queue entry that is a name and not a file yet.
    static func isPending(_ track: Track) -> Bool {
        track.url.scheme == "prism-pending"
    }

    /// Sleep timer: either a deadline or "stop at the end of this track".
    private(set) var sleepEndsAt: Date?
    private(set) var sleepAtEndOfTrack = false

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let equalizer = AVAudioUnitEQ(numberOfBands: 10)
    private let defaults = UserDefaults.standard

    private var audioFile: AVAudioFile?
    /// The streamed song's player (Streaming and Mixed). Fast start: no EQ on this path yet.
    let network = StreamingPlayback()
    /// Mixed: the saved copy of a streamed song is started once it has played for a while.
    private var mixedCacheStarted = false
    /// A streamed song that will not play is handed back here, to be saved and played instead.
    var streamFallback: ((Track, @escaping (Track?) -> Void) -> Void)?
    /// Mixed: starts saving a streamed song in the background.
    var cacheWhileStreaming: ((Track) -> Void)?
    /// Mixed: removes a streamed song's saved copy once it has ended.
    var discardCache: ((Track) -> Void)?
    /// The one format the node → EQ → mixer chain is connected with, chosen from
    /// the first file that plays and then **never changed**. Anything that does
    /// not match is converted into it (see `StreamConverter`), because
    /// reconnecting the graph mid-queue is exactly what used to make a track
    /// change audible.
    private var canonicalFormat: AVAudioFormat?
    /// The converter currently feeding the node, when the file disagrees with
    /// the graph's format. Held so it can be cancelled on a skip or a seek.
    private var streamer: StreamConverter?
    private var lyricsRequestID: String?
    /// True when an audio interruption began while the track was playing (see `handleInterruption`).
    private var interruptedWhilePlaying = false
    private var timer: Timer?
    private var lastTick: CFTimeInterval = 0
    private var isAdvancing = false
    /// Bumped on every load. `node.stop()` runs the previous segment's
    /// completion handler, which used to be mistaken for "this track ended" —
    /// so seeking past it paused the player, and skipping quickly ran the queue
    /// twice.
    private var loadToken = 0
    private var sessionConfigured = false
    /// AVAudioPlayer fallback: used when the engine cannot take a file (some
    /// AAC/`.m4a` containers come back with a zero-length frame count).
    private let fallback = FallbackPlayer()

    private enum Keys {
        static let lastTrack = "prism.player.lastTrackID"
        static let lastTime = "prism.player.lastTime"
        static let volumeNote = "prism.player.unused"
        static let onlineLyrics = "prism.player.onlineLyrics"
        static let replayGain = "prism.player.replayGain"
        static let fadeOnPause = "prism.player.fadeOnPause"
        static let bitPerfect = "prism.player.bitPerfect"
    }

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(currentTime / duration, 0), 1)
    }

    var upNext: [Track] {
        guard queueIndex + 1 < queue.count else { return [] }
        return Array(queue[(queueIndex + 1)...])
    }

    var sleepTimerActive: Bool { sleepEndsAt != nil || sleepAtEndOfTrack }

    /// The line being sung. Untimed lyrics never produce an index, so nothing
    /// highlights and nothing scrolls — by design.
    var focusLineIndex: Int? {
        guard let lyrics, lyrics.isSynced else { return nil }
        return LyricParser.activeIndex(lyrics: lyrics.lines, time: currentTime)
    }

    init() {
        onlineLyricsEnabled = defaults.object(forKey: Keys.onlineLyrics) as? Bool ?? true
        replayGainEnabled = defaults.object(forKey: Keys.replayGain) as? Bool ?? true
        fadeOnPause = defaults.object(forKey: Keys.fadeOnPause) as? Bool ?? true
        bitPerfectMode = defaults.object(forKey: Keys.bitPerfect) as? Bool ?? false
        fallback.onFinish = { [weak self] in
            guard let self else { return }
            self.segmentFinished(segmentIndex: self.queueIndex)
        }
        engine.attach(node)
        engine.attach(equalizer)
        configureEqualizerBands()
        configureRemoteCommands()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRouteChange(_:)),
            name: AVAudioSession.routeChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            forName: StreamCache.artworkSettingChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.refreshArtwork() }
        }
    }

    /// The artwork source or quality changed. The song playing and the next few re-read their
    /// covers under the new setting. Without this the player kept the cover it was given when the
    /// song loaded, while the rows had already moved on to the new picture.
    @MainActor
    func refreshArtwork() async {
        guard queue.indices.contains(queueIndex) else { return }
        let upper = min(queue.count, queueIndex + 9)
        for index in queueIndex..<upper where queue.indices.contains(index) {
            let track = queue[index]
            guard !Self.isPending(track),
                  track.youTubeArtwork != nil || track.jioSaavnArtwork != nil,
                  let data = await StreamCache.shared.currentArtwork(for: track)
            else { continue }
            // The queue may have moved while the picture was fetched: only write to the entry
            // that is still this song.
            if queue.indices.contains(index), queue[index].id == track.id {
                queue[index].artworkData = data
            }
            if current?.id == track.id {
                current?.artworkData = data
                palette = ArtworkPalette.colors(for: data, key: StreamCache.artworkKey(track.id))
            }
        }
    }

    deinit {
        timer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Queue

    /// Shows what is already known about a track that is still being resolved.
    /// No audio, no queue of real files — just enough for the player to open
    /// and say that it is working.
    func prepare(_ track: Track) {
        // Whatever was playing stops: the player is about to describe something
        // else, and two tracks at once would be a lie.
        stop()
        queue = [track]
        queueIndex = 0
        current = track
        duration = track.duration
        currentTime = 0
        isPlaying = false
        isPreparing = true
        lastError = nil
        palette = ArtworkPalette.colors(for: track.artworkData, key: StreamCache.artworkKey(track.id))
        Trace.mark("remote.prepare")
    }

    /// The resolution failed: say why in the player, which is already open.
    func abortPreparation(_ message: String) {
        isPreparing = false
        isPlaying = false
        lastError = message
    }

    /// Puts the same song from a better source in place of the one playing, and returns to the same
    /// moment in it. The queue keeps its order and its position.
    func upgradeCurrent(to track: Track) {
        guard queue.indices.contains(queueIndex) else { return }
        let resume = currentTime
        let wasPlaying = isPlaying
        var tracks = queue
        tracks[queueIndex] = track
        // Loading the new stream is what changes the sound; the seek then puts it back in place.
        upgrading = true
        play(track, in: tracks)
        upgrading = false
        seek(to: resume)
        if !wasPlaying { pause() }
        Trace.mark("quality: now playing \(track.bitrateKbps) kbps")
    }

    func play(_ track: Track, in tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        if !upgrading { SongLoadLog.tappedIfIdle(track.title) }
        isPreparing = false
        if shuffle, let index = tracks.firstIndex(of: track) {
            var rest = tracks
            rest.remove(at: index)
            rest.shuffle()
            queue = [track] + rest
            queueIndex = 0
        } else {
            queue = tracks
            queueIndex = tracks.firstIndex(of: track) ?? 0
        }
        loadCurrent(from: 0, autoplay: true)
    }

    func playAll(_ tracks: [Track], shuffled: Bool = false) {
        guard !tracks.isEmpty else { return }
        if shuffled != shuffle { shuffle = shuffled }
        queue = shuffled ? tracks.shuffled() : tracks
        queueIndex = 0
        if !upgrading, let first = queue.first { SongLoadLog.tappedIfIdle(first.title) }
        loadCurrent(from: 0, autoplay: true)
    }

    /// Appends entries that are still only names. Ordinary queue entries from
    /// here on: the queue screen lists them, `upNext` counts them, and the engine
    /// resolves each one as it reaches it.
    func enqueue(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        queue.append(contentsOf: tracks)
    }

    func playNext(_ track: Track) {
        guard queueIndex + 1 <= queue.count else { return }
        queue.insert(track, at: queueIndex + 1)
    }

    func jump(to index: Int) {
        guard queue.indices.contains(index) else { return }
        queueIndex = index
        loadCurrent(from: 0, autoplay: true)
    }

    /// Drops everything after the current track.
    func clearUpNext() {
        guard queue.indices.contains(queueIndex) else { return }
        queue = [queue[queueIndex]]
        queueIndex = 0
    }

    func removeFromQueue(at index: Int) {
        guard queue.indices.contains(index), index != queueIndex else { return }
        queue.remove(at: index)
        if index < queueIndex { queueIndex -= 1 }
    }

    /// Moves a queued song to just after the one playing now. The playing song never moves.
    func playNextFromQueue(at index: Int) {
        guard queue.indices.contains(index), index != queueIndex, index != queueIndex + 1 else { return }
        let track = queue.remove(at: index)
        if index < queueIndex { queueIndex -= 1 }
        queue.insert(track, at: min(queue.count, queueIndex + 1))
    }

    /// Swaps a queued song with its neighbour above or below. Neither the playing song nor
    /// the one it swaps with is the playing song, so the current position is kept.
    /// Moves an upcoming song to another upcoming place. The playing song, and the ones before it,
    /// stay where they are, so the index of the song playing now never changes.
    func moveUpcoming(from index: Int, to target: Int) {
        let first = queueIndex + 1
        guard index != target, queue.indices.contains(index), queue.indices.contains(target),
              index >= first, target >= first else { return }
        let item = queue.remove(at: index)
        queue.insert(item, at: target)
    }

    func moveInQueue(at index: Int, by offset: Int) {
        let target = index + offset
        guard queue.indices.contains(index), queue.indices.contains(target),
              index != queueIndex, target != queueIndex else { return }
        queue.swapAt(index, target)
    }

    // MARK: - Transport

    func togglePlayPause() {
        if isPlaying { pause() } else { resume() }
    }

    func resume() {
        if network.isLoaded {
            activateSession()
            network.play()
            isPlaying = true
            startClock()
            updateNowPlaying()
            return
        }
        if fallback.isLoaded {
            activateSession()
            fallback.play()
            isPlaying = true
            startClock()
            updateNowPlaying()
            return
        }
        guard audioFile != nil else {
            // Nothing is loaded (a load was cancelled or failed). Pressing play used to do nothing, so
            // the icon stayed on play. The current song is started again instead.
            Trace.mark("resume: nothing loaded, starting \(current?.title.prefix(18) ?? "none")")
            if let current { play(current, in: queue.isEmpty ? [current] : queue) }
            return
        }
        activateSession()
        do {
            if !engine.isRunning { try engine.start() }
            if fadeOnPause {
                node.volume = 0
                node.play()
                rampVolume(to: 1, seconds: 0.07)
            } else {
                node.volume = 1
                node.play()
            }
            isPlaying = true
            startClock()
            updateNowPlaying()
        } catch {
            isPlaying = false
        }
    }

    func pause() {
        fallback.pause()
        network.pause()
        if fadeOnPause, audioFile != nil, !fallback.isLoaded, node.isPlaying {
            rampVolume(to: 0, seconds: 0.07) { [weak self] in
                self?.node.pause()
                self?.node.volume = 1
            }
        } else {
            node.pause()
        }
        isPlaying = false
        stopClock()
        persistPosition()
        updateNowPlaying()
    }

    /// Steps the player node's own volume over a few frames. A generation
    /// counter makes a quick pause→play→pause cancel the earlier ramp, which a
    /// plain animation would otherwise leave half-finished.
    private var fadeGeneration = 0

    private func rampVolume(to target: Float, seconds: Double, completion: (() -> Void)? = nil) {
        fadeGeneration += 1
        let generation = fadeGeneration
        let steps = max(1, Int(seconds / 0.01))
        let from = node.volume
        for step in 1...steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds * Double(step) / Double(steps)) { [weak self] in
                guard let self, self.fadeGeneration == generation else { return }
                self.node.volume = from + (target - from) * Float(step) / Float(steps)
                if step == steps { completion?() }
            }
        }
    }

    func next() {
        advance(by: 1, userInitiated: true)
    }

    func previous() {
        if currentTime > 3 {
            seek(to: 0)
        } else {
            advance(by: -1, userInitiated: true)
        }
    }

    func seek(to time: TimeInterval) {
        guard current != nil else { return }
        let clamped = min(max(0, time), max(0, duration - 0.15))
        let wasPlaying = isPlaying
        if network.isLoaded {
            network.seek(to: clamped)
            currentTime = clamped
            updateNowPlaying()
            return
        }
        if fallback.isLoaded {
            fallback.currentTime = clamped
            currentTime = clamped
            if wasPlaying { fallback.play() } else { fallback.pause() }
            updateNowPlaying()
            return
        }
        loadCurrent(from: clamped, autoplay: wasPlaying)
    }

    func stop() {
        fallback.stop()
        network.stop()
        streamer?.cancel()
        streamer = nil
        node.stop()
        stopClock()
        isPlaying = false
        isPreparing = false
        current = nil
        audioFile = nil
        queue = []
        currentTime = 0
        duration = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Sleep timer

    func setSleep(minutes: Int) {
        sleepAtEndOfTrack = false
        sleepEndsAt = Date().addingTimeInterval(TimeInterval(minutes * 60))
        startClock()
    }

    func setSleepEndOfTrack() {
        sleepEndsAt = nil
        sleepAtEndOfTrack = true
    }

    func clearSleepTimer() {
        sleepEndsAt = nil
        sleepAtEndOfTrack = false
    }

    var sleepRemainingMinutes: Int? {
        guard let ends = sleepEndsAt else { return nil }
        return max(0, Int(ends.timeIntervalSinceNow / 60))
    }

    // MARK: - Restore

    /// Brings back the last track, paused, so the dock is not empty on launch.
    func restoreLast(from tracks: [Track]) {
        guard current == nil else { return }
        guard let id = defaults.string(forKey: Keys.lastTrack),
              let track = tracks.first(where: { $0.id == id })
        else { return }
        let position = defaults.double(forKey: Keys.lastTime)
        queue = tracks
        queueIndex = tracks.firstIndex(of: track) ?? 0
        loadCurrent(from: min(position, max(0, track.duration - 1)), autoplay: false)
    }

    func persistPosition() {
        guard let current else { return }
        defaults.set(current.id, forKey: Keys.lastTrack)
        defaults.set(currentTime, forKey: Keys.lastTime)
    }

    // MARK: - Loading

    private func loadCurrent(from time: TimeInterval, autoplay: Bool) {
        guard queue.indices.contains(queueIndex) else { return }
        let track = queue[queueIndex]
        // The gain belongs to this song. It was only set when the setting changed, so the last song's
        // level carried over into this one.
        applyEqualizer()

        // A pending entry has a title and no audio: YouTube Music put it here and
        // the streaming layer is fetching the file. Ask, swap the real file in
        // where the name is, and come back through this method.
        if Self.isPending(track) {
            // Silence what was playing first. The previous song is still sounding in the engine
            // until it is stopped here; left running, it played on under this entry's name when
            // the resolution failed, which is the "the last song starts again" the owner heard.
            streamer?.cancel()
            streamer = nil
            node.stop()
            fallback.stop()
            network.stop()
            audioFile = nil
            stopClock()
            current = track
            duration = track.duration
            currentTime = 0
            palette = Self.fallbackPalette
            lastError = nil
            isPlaying = false
            isPreparing = true
            guard let resolve = resolvePending else {
                isPreparing = false
                lastError = "Nothing can resolve \(track.title)."
                return
            }
            let index = queueIndex
            let requested = track
            loadToken &+= 1
            let token = loadToken
            Trace.mark("pending.resolve \(track.title.prefix(20))")
            resolve(requested) { [weak self] resolved in
                DispatchQueue.main.async {
                    guard let self, token == self.loadToken else { return }
                    self.isPreparing = false
                    guard let resolved else {
                        self.lastError = "Could not load \(requested.title)."
                        return
                    }
                    if self.queue.indices.contains(index), self.queue[index].id == requested.id {
                        self.queue[index] = resolved
                        self.queueIndex = index
                        self.loadCurrent(from: 0, autoplay: autoplay)
                    } else if let spot = self.queue.firstIndex(where: { $0.id == requested.id }) {
                        // The listener moved on while this resolved: keep the
                        // audio for when it comes round again, but do not hijack
                        // what is playing now.
                        self.queue[spot] = resolved
                    }
                }
            }
            return
        }

        activateSession()
        let loadBegan = CACurrentMediaTime()
        loadToken &+= 1
        let token = loadToken
        current = track
        duration = track.duration
        currentTime = time
        palette = ArtworkPalette.colors(for: track.artworkData, key: StreamCache.artworkKey(track.id))
        loadLyrics(for: track)

        // The node is stopped — it must be, to drop what it was scheduling —
        // but the engine is not. Stopping and resetting the engine here was the
        // reason a track change was not instant: it tears down the render graph,
        // and rebuilding it costs a start-up. Crest never stops its engine
        // between songs; it changes what feeds it.
        streamer?.cancel()
        streamer = nil
        node.stop()
        fallback.stop()
        network.stop()
        audioFile = nil
        lastError = nil

        if track.streamKey != nil {
            startStream(track: track, at: time, autoplay: autoplay)
            return
        }

        guard let file = try? AVAudioFile(forReading: OpusMP4.playableURL(for: track.url)) else {
            // Opus in an MP4 is the one container the system cannot open at all.
            // Decode it once, then come back and play the result.
            if beginOpusConversion(track: track) { return }
            startFallback(track: track, at: time, autoplay: autoplay, reason: Self.openFailureReason(for: track.url))
            return
        }
        audioFile = file
        isPreparing = false
        // A converted Opus file had no duration when it was scanned, because
        // nothing could open it. The decoded file knows.
        if duration <= 0 {
            duration = Double(file.length) / max(1, file.processingFormat.sampleRate)
        }

        let format = file.processingFormat
        let canonical = canonicalFormat ?? Self.canonical(for: format)
        if canonicalFormat == nil {
            Trace.mark("graph.connect")
            engine.disconnectNodeOutput(node)
            engine.disconnectNodeOutput(equalizer)
            engine.connect(node, to: equalizer, format: canonical)
            engine.connect(equalizer, to: engine.mainMixerNode, format: canonical)
            canonicalFormat = canonical
        }

        let scheduled: Bool
        if Self.matches(canonical, format) {
            scheduled = schedule(file: file, segmentIndex: queueIndex, startAt: time, token: token)
        } else {
            scheduled = startConversion(file: file, segmentIndex: queueIndex, startAt: time, token: token)
        }

        guard scheduled else {
            startFallback(track: track, at: time, autoplay: autoplay, reason: "nothing to schedule (zero-length audio)")
            return
        }

        do {
            if !engine.isRunning {
                Trace.mark("engine.start")
                engine.prepare()
                try engine.start()
            }
            if autoplay {
                node.play()
                isPlaying = true
                startClock()
                SongLoadLog.ready(track)
            } else {
                isPlaying = false
                stopClock()
            }
            updateNowPlaying()
            persistPosition()
            // The number that matters for "instant": selection to sound.
            Trace.mark(String(format: "track.ready %.0f ms", (CACurrentMediaTime() - loadBegan) * 1000))
        } catch {
            startFallback(track: track, at: time, autoplay: autoplay, reason: error.localizedDescription)
        }
    }

    /// Opus in an MP4: decode the whole file to PCM once, in the background,
    /// then load it again. Returns true when a conversion was started, which
    /// tells the caller not to fall back to `AVAudioPlayer` — it would fail for
    /// the same reason.
    private var conversionsInFlight: Set<String> = []

    private func beginOpusConversion(track: Track) -> Bool {
        guard MP4Probe.read(contentsOf: track.url)?.codecs.contains("Opus") == true else { return false }
        guard !conversionsInFlight.contains(track.id) else { return true }
        conversionsInFlight.insert(track.id)
        lastError = "Opus audio — converting once, then it plays."
        Trace.mark("opus.convert.begin")

        let position = currentTime
        let wasPlaying = isPlaying

        Task.detached(priority: .userInitiated) { [weak self] in
            let outcome = Result { try OpusMP4.convert(url: track.url) }
            await MainActor.run {
                guard let self else { return }
                self.conversionsInFlight.remove(track.id)
                switch outcome {
                case .success:
                    self.lastError = nil
                    guard self.current?.id == track.id else { return }
                    self.loadCurrent(from: position, autoplay: wasPlaying)
                case .failure:
                    self.lastError = "Opus conversion failed — the file may be damaged."
                }
            }
        }
        return true
    }

    /// AVFoundation's own message is "the operation could not be completed".
    /// The container names its codec, so ask it.
    private static func openFailureReason(for url: URL) -> String {
        guard let info = MP4Probe.read(contentsOf: url) else {
            return "AVAudioFile could not open the file"
        }
        if let explanation = info.explanation {
            return explanation
        }
        return "AVAudioFile could not open the file (\(info.codecLabel) audio)"
    }

    /// Last resort that always makes sound: hand the file to AVAudioPlayer.
    /// No gapless and no EQ, but silence is not an option, and the reason is
    /// kept in `lastError` so the failure can be diagnosed instead of guessed.
    private func startFallback(track: Track, at time: TimeInterval, autoplay: Bool, reason: String) {
        Trace.mark("fallback(\(reason.prefix(40)))")
        isPreparing = false
        engine.stop()
        node.stop()
        audioFile = nil
        do {
            try fallback.load(url: track.url, at: time)
            isPlaying = autoplay
            if autoplay { fallback.play() } else { fallback.pause() }
            if autoplay { SongLoadLog.ready(track) }
            duration = fallback.duration > 0 ? fallback.duration : track.duration
            currentTime = time
            lastError = "Engine fallback: \(reason)"
            if autoplay { startClock() } else { stopClock() }
            updateNowPlaying()
        } catch {
            isPlaying = false
            stopClock()
            lastError = "\(reason) / \(error.localizedDescription)"
        }
    }

    // MARK: - Streaming

    /// Plays the song from its network address. The file engine is stopped while a song streams;
    /// it starts again for the next file song.
    private func startStream(track: Track, at time: TimeInterval, autoplay: Bool) {
        Trace.mark("stream \(track.title.prefix(20))")
        isPreparing = false
        engine.stop()
        node.stop()
        audioFile = nil
        mixedCacheStarted = false
        network.onFinish = { [weak self] in self?.streamFinished() }
        network.onFailure = { [weak self] message in self?.streamFailed(message) }
        network.onReady = { [weak self] in
            guard let self, let track = self.current else { return }
            SongLoadLog.ready(track)
        }
        network.load(url: track.url, headers: track.streamHeaders ?? [:], at: time, autoplay: autoplay)
        duration = track.duration
        currentTime = time
        isPlaying = autoplay
        lastError = nil
        if autoplay { startClock() } else { stopClock() }
        updateNowPlaying()
    }

    private func streamFinished() {
        if DevOptions.shared.songSource == .mixed, queue.indices.contains(queueIndex) {
            discardCache?(queue[queueIndex])
        }
        network.stop()
        advance(by: 1, userInitiated: false)
    }

    /// The stream would not play. The song is saved in the background and played from the saved
    /// copy, from the same place, so the listener hears a short pause rather than a skip.
    private func streamFailed(_ message: String) {
        Trace.mark("stream failed: \(message.prefix(40))")
        if let track = current { SongLoadLog.failedOver(track, reason: message) }
        network.stop()
        guard queue.indices.contains(queueIndex), let saveAndPlay = streamFallback else {
            isPlaying = false
            stopClock()
            lastError = message
            return
        }
        let index = queueIndex
        let requested = queue[index]
        let resumeAt = currentTime
        isPreparing = true
        isPlaying = false
        stopClock()
        saveAndPlay(requested) { [weak self] saved in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isPreparing = false
                guard let saved else {
                    self.lastError = "Could not play \(requested.title)."
                    return
                }
                if self.queue.indices.contains(index), self.queue[index].id == requested.id {
                    self.queue[index] = saved
                    self.queueIndex = index
                    self.loadCurrent(from: resumeAt, autoplay: true)
                }
            }
        }
    }

    /// Schedules one file (from an optional offset) on the node, then the next
    /// queue entry right behind it — that is what makes album playback gapless.
    @discardableResult
    private func schedule(file: AVAudioFile, segmentIndex: Int, startAt time: TimeInterval, token: Int) -> Bool {
        let format = file.processingFormat
        let startFrame = AVAudioFramePosition(max(0, time) * format.sampleRate)
        let remaining = AVAudioFrameCount(max(0, file.length - startFrame))
        guard remaining > 0 else { return false }

        isAdvancing = true
        node.scheduleSegment(file, startingFrame: startFrame, frameCount: remaining, at: nil) { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                // A stale completion (the node was stopped by a seek, a skip or
                // a new track) must not touch the current session at all.
                guard token == self.loadToken, self.isAdvancing else { return }
                self.isAdvancing = false
                self.segmentFinished(segmentIndex: segmentIndex)
            }
        }

        scheduleUpcoming(after: segmentIndex)
        return true
    }

    /// The graph's format. The first file's, when it is something ordinary —
    /// keeping it means a library that is all 44.1 kHz stays on the zero-copy
    /// path. Anything exotic is normalised instead of forcing the whole graph
    /// into it.
    private static func canonical(for format: AVAudioFormat) -> AVAudioFormat {
        let ordinaryChannels = format.channelCount == 1 || format.channelCount == 2
        let ordinaryRate = format.sampleRate >= 22_050 && format.sampleRate <= 192_000
        if ordinaryChannels, ordinaryRate,
           let standard = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: format.channelCount) {
            return standard
        }
        // 48 kHz stereo is only refused for impossible arguments, so falling
        // back to the file's own format keeps this total rather than optional.
        return AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2) ?? format
    }

    /// Converts a mismatched file into the graph's format as it plays.
    private func startConversion(file: AVAudioFile, segmentIndex: Int, startAt time: TimeInterval, token: Int) -> Bool {
        guard let canonical = canonicalFormat else { return false }
        isAdvancing = true
        guard let converter = StreamConverter.make(
            file: file,
            target: canonical,
            node: node,
            startAt: time,
            onFinish: { [weak self] in
                guard let self, token == self.loadToken, self.isAdvancing else { return }
                self.isAdvancing = false
                self.segmentFinished(segmentIndex: segmentIndex)
            },
            onFailure: { [weak self] reason in
                guard let self, token == self.loadToken else { return }
                self.isAdvancing = false
                let track = self.queue.indices.contains(segmentIndex) ? self.queue[segmentIndex] : nil
                if let track {
                    self.startFallback(track: track, at: time, autoplay: true, reason: "conversion: \(reason)")
                }
            }
        ) else {
            isAdvancing = false
            return false
        }
        streamer = converter
        Trace.mark("convert.start \(Int(file.processingFormat.sampleRate))→\(Int(canonical.sampleRate))")
        converter.start()
        return true
    }

    /// Whether two formats can share one connection. A player node schedules in
    /// one format at a time, so anything else has to reconfigure.
    private static func matches(_ a: AVAudioFormat, _ b: AVAudioFormat) -> Bool {
        a.sampleRate == b.sampleRate
            && a.channelCount == b.channelCount
            && a.commonFormat == b.commonFormat
            && a.isInterleaved == b.isInterleaved
    }

    /// Queues the next entry onto the same node (no gap). Only one extra entry
    /// is kept scheduled: the rest is queued as each one starts.
    private func scheduleUpcoming(after index: Int) {
        let nextIndex = index + 1
        guard queue.indices.contains(nextIndex) else { return }
        guard !Self.isPending(queue[nextIndex]) else { return }
        guard let file = try? AVAudioFile(forReading: OpusMP4.playableURL(for: queue[nextIndex].url)) else { return }
        let format = file.processingFormat
        // Only preload what can be scheduled on the current graph: a different
        // rate means a reconnect, which has to happen at the boundary instead.
        guard let connected = canonicalFormat, Self.matches(connected, format) else { return }
        node.scheduleFile(file, at: nil, completionHandler: nil)
    }

    private func segmentFinished(segmentIndex: Int) {
        // A finish that arrives while a load is resolving, or while the current entry is still a
        // pending placeholder, belongs to audio that was just stopped. It must not move the queue
        // on, or the next entry (or the one before it) starts in place of the song that failed.
        if isPreparing { return }
        if let current, Self.isPending(current) { return }

        switch repeatMode {
        case .one:
            loadCurrent(from: 0, autoplay: true)
            return
        default:
            break
        }

        if sleepAtEndOfTrack {
            clearSleepTimer()
            pause()
            return
        }

        let nextIndex = segmentIndex + 1
        if queue.indices.contains(nextIndex) {
            queueIndex = nextIndex
            if Self.isPending(queue[nextIndex]) {
                // Nothing was preloaded for this one — it had no file when the
                // previous track was scheduled. Resolving it starts playback.
                loadCurrent(from: 0, autoplay: true)
                return
            }
            if fallback.isLoaded {
                // Fallback playback owns its own file: the next track must be
                // loaded through the normal path rather than scheduled.
                loadCurrent(from: 0, autoplay: true)
                return
            }
            current = queue[nextIndex]
            duration = queue[nextIndex].duration
            currentTime = 0
            palette = ArtworkPalette.colors(for: queue[nextIndex].artworkData, key: StreamCache.artworkKey(queue[nextIndex].id))
            if let file = try? AVAudioFile(forReading: OpusMP4.playableURL(for: queue[nextIndex].url)) {
                audioFile = file
            }
            loadLyrics(for: queue[nextIndex])
            scheduleUpcoming(after: nextIndex)
            updateNowPlaying()
            persistPosition()
        } else if repeatMode == .all, !queue.isEmpty {
            queueIndex = 0
            loadCurrent(from: 0, autoplay: true)
        } else {
            pause()
            currentTime = 0
        }
    }

    private func advance(by delta: Int, userInitiated: Bool) {
        guard !queue.isEmpty else { return }
        var nextIndex = queueIndex + delta
        if nextIndex >= queue.count {
            nextIndex = (repeatMode == .all || userInitiated) ? 0 : queue.count - 1
        }
        if nextIndex < 0 { nextIndex = 0 }
        queueIndex = nextIndex
        loadCurrent(from: 0, autoplay: true)
    }

    /// Reorders what is left of the queue around the current track, so toggling
    /// shuffle never interrupts playback.
    private func applyShuffle() {
        guard let current else { return }
        var rest = queue
        if let index = rest.firstIndex(of: current) {
            rest.remove(at: index)
            if shuffle { rest.shuffle() }
            queue = [current] + rest
            queueIndex = 0
        }
    }

    // MARK: - Lyrics

    /// Fetches the lyrics of the song playing again, after the source was changed in the panel.
    func reloadLyrics() {
        guard let track = current else { return }
        loadLyrics(for: track)
    }

    /// The first artist of a credit: "A, B" and "A & B" are read as "A", for a search.
    static func primaryArtist(_ credit: String) -> String {
        var first = credit
        for separator in [",", " & ", " feat. ", " ft. ", " x "] {
            if let range = first.range(of: separator, options: .caseInsensitive) {
                first = String(first[..<range.lowerBound])
            }
        }
        return first.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Streamed songs that came without an album, asked of Deezer's public search one at a time. Each
    /// song is asked once per run; a song that is not found stays as it was.
    private var metadataAsked = Set<String>()

    func resolveMissingAlbums() {
        let pending = queue.filter { $0.videoID != nil && $0.album.isEmpty && !metadataAsked.contains($0.id) }
        guard !pending.isEmpty else { return }
        for song in pending { metadataAsked.insert(song.id) }
        Task { [weak self] in
            for song in pending {
                let found = await MetadataLookup.find(title: song.title, artist: song.artist, duration: song.duration)
                await MainActor.run {
                    guard let self, let found else { return }
                    self.adoptMetadata(album: found.album, artist: found.artist, for: song.id)
                }
            }
        }
    }

    /// Fills in a missing album or artist from what the lyric source states for the same song. Only the
    /// song that is still in the queue at that id is changed, and only where the song has nothing.
    private func adoptMetadata(_ document: LyricsDocument, for id: String) {
        adoptMetadata(album: document.album, artist: document.artist, for: id)
    }

    /// Fills only the fields that are empty, so a name the listener's library already has is kept.
    func adoptMetadata(album: String?, artist: String?, for id: String) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        var song = queue[index]
        var changed = false
        if song.album.isEmpty, let album, !album.isEmpty {
            song.album = album
            changed = true
        }
        if song.artist.isEmpty, let artist, !artist.isEmpty {
            song.artist = artist
            changed = true
        }
        guard changed else { return }
        queue[index] = song
        if current?.id == id { current = song }
    }

    private func loadLyrics(for track: Track) {
        lyrics = nil
        lyricsRequestID = track.id
        let wantsRemote = onlineLyricsEnabled
        let provider = LyricsPrefs.shared.provider
        LyricsRace.shared.begin(track.id)
        // The search is made with the first artist, the title and the duration: never with the line
        // shown under the name, which can be an album, a year or a list of several artists.
        let searchArtist = Self.primaryArtist(track.artist)
        Task.detached(priority: .utility) { [weak self] in
            // Filesystem first: it is instant and it is the owner's own data.
            var document = LyricsProvider.load(for: track)
            if document == nil, wantsRemote, provider == .auto {
                // Auto asks every source at once. The first with lyrics is shown; the rest are still
                // checked, so the pen can grey out the ones that do not have this song.
                await RemoteLyrics.race(
                    title: track.title,
                    artist: searchArtist,
                    album: track.album,
                    duration: track.duration,
                    videoID: track.videoID,
                    onFound: { found in
                        Task { @MainActor in
                            guard let self, self.lyricsRequestID == track.id else { return }
                            self.lyrics = found
                            self.adoptMetadata(found, for: track.id)
                        }
                    },
                    onChecked: { source, found in
                        Task { @MainActor in
                            LyricsRace.shared.record(source, found: found, for: track.id)
                        }
                    }
                )
                return
            }
            if document == nil, wantsRemote {
                document = await RemoteLyrics.fetch(
                    title: track.title,
                    artist: searchArtist,
                    album: track.album,
                    duration: track.duration,
                    videoID: track.videoID,
                    provider: provider
                )
                let found = document != nil
                let fetched = document
                await MainActor.run {
                    LyricsRace.shared.record(provider, found: found, for: track.id)
                    if let fetched { self?.adoptMetadata(fetched, for: track.id) }
                }
                if !found {
                    // The source the owner picked has no lyrics for this song. The others are asked,
                    // and the first with lyrics is shown, as Auto does.
                    await RemoteLyrics.race(
                        title: track.title,
                        artist: track.artist,
                        album: track.album,
                        duration: track.duration,
                        videoID: track.videoID,
                        exclude: provider,
                        onFound: { found in
                            Task { @MainActor in
                                guard let self, self.lyricsRequestID == track.id else { return }
                                self.lyrics = found
                                self.adoptMetadata(found, for: track.id)
                            }
                        },
                        onChecked: { source, found in
                            Task { @MainActor in
                                LyricsRace.shared.record(source, found: found, for: track.id)
                            }
                        }
                    )
                    return
                }
            }
            let resolved = document
            await MainActor.run {
                guard let self, self.lyricsRequestID == track.id else { return }
                self.lyrics = resolved
            }
        }
    }

    // MARK: - Clock

    private func startClock() {
        stopClock()
        lastTick = CACurrentMediaTime()
        let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        // Five a second, the rate this player has always rendered at. The clock exists
        // so that only the views showing time pay for it, not to raise the rate.
        PlaybackClock.shared.start(interval: 1.0 / 5.0)
    }

    private func stopClock() {
        timer?.invalidate()
        timer = nil
        PlaybackClock.shared.stop()
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let delta = now - lastTick
        lastTick = now

        // SponsorBlock: skips off-topic music segments of YouTube songs when the Playback setting is on.
        SponsorBlockSkipper.shared.observe(videoID: current?.videoID, position: currentTime, isPlaying: isPlaying) { [weak self] time in
            self?.seek(to: time)
        }

        if isPlaying {
            let next: TimeInterval
            if fallback.isLoaded {
                // AVAudioPlayer owns the position; the wall clock would drift.
                next = min(duration, fallback.currentTime)
            } else if network.isLoaded {
                // The stream owns the position, as AVAudioPlayer does for the fallback.
                next = network.currentTime
                if network.duration > 0 { duration = network.duration }
                // Mixed: after 20 seconds of streaming, start saving the song in the background.
                if DevOptions.shared.songSource == .mixed, !mixedCacheStarted, next >= 20,
                   queue.indices.contains(queueIndex) {
                    mixedCacheStarted = true
                    cacheWhileStreaming?(queue[queueIndex])
                }
            } else {
                // Wall-clock advance: playback is real-time, and this survives
                // the node's sample counter spanning several segments.
                next = min(duration, currentTime + delta)
            }
            // Publishing is throttled, not the integration: a seek backwards must land
            // immediately, everything else waits for the clock's interval.
            currentTime = next
        }

        if let ends = sleepEndsAt, Date() >= ends {
            clearSleepTimer()
            pause()
        }
    }

    // MARK: - Equalizer

    private func configureEqualizerBands() {
        for (index, band) in equalizer.bands.enumerated() {
            band.filterType = .parametric
            band.frequency = Float(equalizerFrequencies[min(index, equalizerFrequencies.count - 1)])
            band.bandwidth = 1.0
            band.gain = 0
            band.bypass = false
        }
        equalizer.globalGain = 0
    }

    private func applyEqualizer() {
        let preset = EqualizerPresets.preset(id: equalizerPresetID)
        for (index, band) in equalizer.bands.enumerated() {
            let gain = index < preset.gains.count ? preset.gains[index] : 0
            band.gain = Float(min(max(gain, equalizerMinGain), equalizerMaxGain))
        }
        equalizer.globalGain = Float(replayGainDB ?? 0)
        // The bypass is the mode: every band stays configured, so turning it
        // off restores exactly the curve that was there.
        equalizer.bypass = bitPerfectMode
    }

    /// Track gain, album gain, or neither. Album gain wins when the whole album
    /// is queued, because that is the point of it: consistent level between
    /// tracks, not between songs from different records.
    private var replayGainDB: Double? {
        guard replayGainEnabled, !bitPerfectMode, let track = current else { return nil }
        let wholeAlbum = queue.allSatisfy { $0.albumKey == track.albumKey }
        let gain: Double?
        if wholeAlbum, let album = track.replayGainAlbum {
            gain = album
        } else {
            gain = track.replayGainTrack
        }
        guard let gain else { return nil }
        // Never past full scale: the gain is held back so the song's own peak stays at or under 1.0.
        // Without a peak tag there is nothing to check against, so the gain is used as it is.
        guard let peak = track.replayGainTrackPeak, peak > 0 else { return gain }
        return min(gain, -20 * log10(peak))
    }

    // MARK: - Session, lock screen, interruptions

    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        if !sessionConfigured {
            do {
                try session.setCategory(.playback, mode: .default, options: [])
                sessionConfigured = true
            } catch {
                sessionConfigured = false
            }
        }
        try? session.setActive(true)
    }

    private func updateNowPlaying() {
        guard let track = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1 : 0,
        ]
        if let artwork = track.artwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.size) { _ in artwork }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            self?.resume()
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            self?.pause()
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.togglePlayPause()
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            self?.next()
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            self?.previous()
            return .success
        }
        center.stopCommand.addTarget { [weak self] _ in
            // Pause, not `stop()`: the lock screen's Stop should keep the queue for the next play.
            self?.pause()
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self,
                  let position = event as? MPChangePlaybackPositionCommandEvent
            else { return .commandFailed }
            self.seek(to: position.positionTime)
            return .success
        }
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw)
        else { return }
        if type == .began {
            // Only a track that was playing comes back on its own.
            interruptedWhilePlaying = isPlaying
            isPlaying = false
            node.pause()
            stopClock()
            persistPosition()
        } else if type == .ended {
            // Resume only when iOS says it is appropriate (a call ended, not a timer or Siri
            // that the listener dismissed), and the track was playing when it began.
            let options = AVAudioSession.InterruptionOptions(rawValue: (info[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0)
            let shouldResume = options.contains(.shouldResume)
            let wasPlaying = interruptedWhilePlaying
            interruptedWhilePlaying = false
            if shouldResume, wasPlaying {
                resume()
            }
        }
    }

    /// Headphones or another output going away. The engine keeps playing into the speaker unless
    /// something pauses it, so the track is paused, as iOS's own players do.
    @objc private func handleRouteChange(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
              reason == .oldDeviceUnavailable
        else { return }
        if isPlaying {
            pause()
        }
    }

    /// Re-derives the palette from the artwork that is loaded. The workbench's palette
    /// picker calls this: the colours are computed once per track, so choosing another
    /// source has to ask the picture again.
    func refreshPalette() {
        guard let track = current else { return }
        palette = ArtworkPalette.colors(for: track.artworkData, key: StreamCache.artworkKey(track.id))
    }

    static let fallbackPalette: [Color] = [
        Color(red: 0.15, green: 0.15, blue: 0.20),
        Color(red: 0.05, green: 0.05, blue: 0.08),
    ]
}

/// AVAudioPlayer in a box: the engine takes almost everything, but some AAC
/// containers report a zero-length frame count and schedule nothing at all.
/// This makes those play, at the cost of gapless and EQ.
final class FallbackPlayer: NSObject, AVAudioPlayerDelegate {
    var onFinish: (() -> Void)?

    private var player: AVAudioPlayer?

    var isLoaded: Bool { player != nil }
    var duration: TimeInterval { player?.duration ?? 0 }

    var currentTime: TimeInterval {
        get { player?.currentTime ?? 0 }
        set { player?.currentTime = max(0, newValue) }
    }

    func load(url: URL, at time: TimeInterval) throws {
        let new = try AVAudioPlayer(contentsOf: url)
        new.delegate = self
        new.prepareToPlay()
        new.currentTime = max(0, min(time, max(0, new.duration - 0.2)))
        player = new
    }

    func play() { player?.play() }
    func pause() { player?.pause() }

    func stop() {
        player?.stop()
        player = nil
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        onFinish?()
    }
}
