import AVFoundation
import MediaPlayer
import SwiftUI

/// The file player: `AVAudioEngine` → 10-band EQ → mixer, so FLAC/ALAC/WAV
/// play at their own sample rate instead of being resampled by the system.
/// Queue, shuffle and repeat live here; the donor queue in `Prism/Donor/` is
/// wired in later for autoplay and crossfade policies.
final class LocalPlayer: ObservableObject {
    enum RepeatMode: String, CaseIterable {
        case off, all, one

        var symbol: String {
            switch self {
            case .off, .all: return "repeat"
            case .one: return "repeat.1"
            }
        }
    }

    @Published private(set) var current: Track?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var queue: [Track] = []
    @Published private(set) var queueIndex = 0
    @Published private(set) var palette: [Color] = []
    @Published var shuffle = false {
        didSet { if shuffle != oldValue { applyShuffle() } }
    }
    @Published var repeatMode: RepeatMode = .off
    @Published var equalizerPresetID = "flat" { didSet { applyEqualizer() } }

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let equalizer = AVAudioUnitEQ(numberOfBands: 10)
    private var audioFile: AVAudioFile?
    private var seekOffset: TimeInterval = 0
    private var timer: Timer?
    private var isAdvancing = false
    private var sessionConfigured = false

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(currentTime / duration, 0), 1)
    }

    var upNext: [Track] {
        guard !queue.isEmpty else { return [] }
        let start = queueIndex + 1
        guard start < queue.count else { return [] }
        return Array(queue[start...])
    }

    init() {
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
    }

    deinit {
        timer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Transport

    func play(_ track: Track, in tracks: [Track]) {
        guard !tracks.isEmpty else { return }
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
        load(track, from: 0, autoplay: true)
    }

    func playAll(_ tracks: [Track], shuffled: Bool = false) {
        guard !tracks.isEmpty else { return }
        if shuffled != shuffle {
            shuffle = shuffled
        }
        queue = shuffled ? tracks.shuffled() : tracks
        queueIndex = 0
        load(queue[0], from: 0, autoplay: true)
    }

    func togglePlayPause() {
        guard current != nil else { return }
        if isPlaying { pause() } else { resume() }
    }

    func resume() {
        guard audioFile != nil else { return }
        activateSession()
        do {
            if !engine.isRunning { try engine.start() }
            node.play()
            isPlaying = true
            startClock()
            updateNowPlaying()
        } catch {
            isPlaying = false
        }
    }

    func pause() {
        captureTime()
        node.pause()
        isPlaying = false
        stopClock()
        updateNowPlaying()
    }

    func next() {
        advance(by: 1, userInitiated: true)
    }

    func previous() {
        // Apple/Spotify behaviour: restart the track unless we are near its start.
        if currentTime > 3 {
            seek(to: 0)
        } else {
            advance(by: -1, userInitiated: true)
        }
    }

    func seek(to time: TimeInterval) {
        guard let track = current else { return }
        let clamped = min(max(0, time), max(0, duration - 0.1))
        let wasPlaying = isPlaying
        load(track, from: clamped, autoplay: wasPlaying)
    }

    func stop() {
        node.stop()
        timer?.invalidate()
        isPlaying = false
        current = nil
        audioFile = nil
        queue = []
        currentTime = 0
        duration = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Loading

    private func load(_ track: Track, from time: TimeInterval, autoplay: Bool) {
        activateSession()
        current = track
        duration = track.duration
        seekOffset = time
        currentTime = time
        palette = track.artwork?.prismDominantColors() ?? Self.fallbackPalette

        node.stop()
        engine.stop()

        guard let file = try? AVAudioFile(forReading: track.url) else {
            isPlaying = false
            return
        }
        audioFile = file

        let format = file.processingFormat
        engine.disconnectNodeOutput(node)
        engine.disconnectNodeOutput(equalizer)
        engine.connect(node, to: equalizer, format: format)
        engine.connect(equalizer, to: engine.mainMixerNode, format: format)

        let startFrame = AVAudioFramePosition(max(0, time) * format.sampleRate)
        let remaining = AVAudioFrameCount(max(0, file.length - startFrame))
        guard remaining > 0 else {
            isPlaying = false
            return
        }

        isAdvancing = true
        node.scheduleSegment(file, startingFrame: startFrame, frameCount: remaining, at: nil) { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.isAdvancing else { return }
                self.isAdvancing = false
                self.trackFinished()
            }
        }

        do {
            engine.prepare()
            try engine.start()
            if autoplay {
                node.play()
                isPlaying = true
                startClock()
            } else {
                isPlaying = false
            }
            updateNowPlaying()
        } catch {
            isPlaying = false
        }
    }

    private func trackFinished() {
        switch repeatMode {
        case .one:
            if let track = current { load(track, from: 0, autoplay: true) }
        default:
            advance(by: 1, userInitiated: false)
        }
    }

    private func advance(by delta: Int, userInitiated: Bool) {
        guard !queue.isEmpty else { return }
        var nextIndex = queueIndex + delta
        if nextIndex >= queue.count {
            if repeatMode == .all || userInitiated {
                nextIndex = 0
            } else {
                pause()
                seekOffset = 0
                currentTime = 0
                return
            }
        }
        if nextIndex < 0 { nextIndex = 0 }
        queueIndex = nextIndex
        load(queue[nextIndex], from: 0, autoplay: true)
    }

    /// Reorders what is left of the queue around the current track, so
    /// toggling shuffle never interrupts playback.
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

    // MARK: - Clock

    private func startClock() {
        stopClock()
        let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopClock() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        captureTime()
        if currentTime >= duration, isPlaying {
            // The scheduled segment is about to report completion.
            currentTime = duration
        }
    }

    /// Elapsed = the seek offset plus what the node has actually rendered.
    private func captureTime() {
        guard let file = audioFile,
              isPlaying,
              let nodeTime = node.lastRenderTime,
              let playerTime = node.playerTime(forNodeTime: nodeTime)
        else { return }
        let rate = file.processingFormat.sampleRate
        guard rate > 0 else { return }
        let played = Double(playerTime.sampleTime) / rate
        currentTime = min(seekOffset + played, max(0, duration))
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
            isPlaying = false
            node.pause()
            stopClock()
        }
    }

    static let fallbackPalette: [Color] = [
        Color(red: 0.15, green: 0.15, blue: 0.20),
        Color(red: 0.05, green: 0.05, blue: 0.08),
    ]
}
