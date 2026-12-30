import AVFoundation
import Foundation

/// Plays a song straight from the network, so it starts without waiting for the whole file.
///
/// This is the "fast start" path. It is a second engine beside the file engine in `LocalPlayer`,
/// and it does not run through the EQ, ReplayGain or fade-on-pause: those need the file engine.
/// The EQ is to be added here later. A streamed song that fails is reported through `onFailure`,
/// so the caller can fall back to downloading it.
///
/// `LocalPlayer` runs it beside the file engine for streamed songs.
final class StreamingPlayback {
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var isPlaying = false

    /// True while a stream is loaded, so the caller knows which engine owns playback.
    var isLoaded: Bool { item != nil }

    /// Called when the song reaches its end.
    var onFinish: (() -> Void)?
    /// Called when the stream cannot be played. The message says why.
    var onFailure: ((String) -> Void)?
    /// Called once the streamed item is ready to play (the song can start).
    var onReady: (() -> Void)?

    private var player: AVPlayer?
    private var item: AVPlayerItem?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    private var startWatch: Task<Void, Never>?
    private var started = false
    /// How long a stream may take to become ready before it counts as refused.
    private static let startLimit: UInt64 = 12_000_000_000

    /// Starts a stream. `headers` are sent with every request for the audio: YouTube needs the
    /// User-Agent the address was minted under, and nothing else is needed by the other sources.
    func load(url: URL, headers: [String: String], at time: TimeInterval, autoplay: Bool) {
        stop()

        let options: [String: Any] = headers.isEmpty ? [:] : ["AVURLAssetHTTPHeaderFieldsKey": headers]
        let asset = AVURLAsset(url: url, options: options)
        let newItem = AVPlayerItem(asset: asset)
        if SpatialAudio.isOn { SpatialAudio.attach(to: newItem) }
        let newPlayer = AVPlayer(playerItem: newItem)
        newPlayer.automaticallyWaitsToMinimizeStalling = true

        item = newItem
        player = newPlayer
        currentTime = max(0, time)
        started = false
        startWatch = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.startLimit)
            guard !Task.isCancelled, let self, !self.started, self.item != nil else { return }
            self.isPlaying = false
            self.onFailure?("The stream did not start.")
        }

        statusObservation = newItem.observe(\.status, options: [.new]) { [weak self] observed, _ in
            let status = observed.status
            let message = observed.error?.localizedDescription ?? "The stream could not be played."
            Task { @MainActor in
                guard let self else { return }
                if status == .failed {
                    self.isPlaying = false
                    self.onFailure?(message)
                } else if status == .readyToPlay {
                    self.started = true
                    self.onReady?()
                    let seconds = observed.duration.seconds
                    if seconds.isFinite, seconds > 0 { self.duration = seconds }
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: newItem,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isPlaying = false
                self.onFinish?()
            }
        }

        timeObserver = newPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            let seconds = time.seconds
            Task { @MainActor in
                guard let self, seconds.isFinite else { return }
                self.currentTime = seconds
            }
        }

        if time > 0 {
            newPlayer.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if autoplay { play() }
    }

    func play() {
        guard let player else { return }
        player.play()
        isPlaying = true
    }

    func pause() {
        player?.pause()
        isPlaying = false
    }

    func seek(to time: TimeInterval) {
        let target = max(0, min(time, duration > 0 ? duration : time))
        currentTime = target
        player?.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Ends the stream and releases the network request.
    func stop() {
        startWatch?.cancel()
        startWatch = nil
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        statusObservation?.invalidate()
        statusObservation = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        item = nil
        isPlaying = false
        currentTime = 0
        duration = 0
    }
}
