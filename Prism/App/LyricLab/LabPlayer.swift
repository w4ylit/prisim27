import Foundation
import QuartzCore
import SwiftUI

// MARK: - Transport

/// The lab's transport: a silent, timer-driven stand-in for `LocalPlayer`
/// with the same published surface — `current`, `isPlaying`, `currentTime`,
/// `duration`, `queue`, `shuffle`, `repeatMode` — so the lab's player UI is a
/// mechanical retarget away from the real player.
///
/// No audio is produced. The lab exists to exercise the player UI and to
/// time lyrics, so the clock is the only thing that has to be honest: a 0.2 s
/// tick on the main run loop, exactly like the engine's wall clock, plus a
/// rate dial (1×, ½×, ¼×) that makes tap-timing stamps possible.
///
/// Original code for the Lyric Lab, written to Prism's conventions (iOS 15
/// floor, BRIEF §2 respected). Not donor code.
final class LabPlayer: ObservableObject {
    @Published private(set) var current: Track?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var queue: [Track] = []
    @Published private(set) var queueIndex = 0
    @Published var shuffle = false {
        didSet {
            guard shuffle != oldValue, let playing = current else { return }
            var rest = queue
            if let index = rest.firstIndex(of: playing) {
                rest.remove(at: index)
                if shuffle { rest.shuffle() }
                queue = [playing] + rest
                queueIndex = 0
            }
        }
    }
    @Published var repeatMode: LocalPlayer.RepeatMode = .off

    /// 1.0, 0.5 or 0.25 — slows the clock so stamps can be placed precisely.
    @Published private(set) var rate: Double = 1.0

    private var timer: Timer?
    private var lastTick: CFTimeInterval = 0

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(currentTime / duration, 0), 1)
    }

    init() {
        queue = LabFixtures.tracks
        loadCurrent(autoplay: false)
    }

    // MARK: - Queue

    func play(_ track: Track) {
        guard let index = queue.firstIndex(of: track) else { return }
        queueIndex = index
        loadCurrent(autoplay: true)
    }

    func jump(to index: Int) {
        guard queue.indices.contains(index) else { return }
        queueIndex = index
        loadCurrent(autoplay: true)
    }

    func next() { advance(by: 1) }

    func previous() {
        if currentTime > 3 { seek(to: 0) } else { advance(by: -1) }
    }

    // MARK: - Transport

    func togglePlayPause() {
        if isPlaying { pause() } else { resume() }
    }

    func resume() {
        guard current != nil else { return }
        isPlaying = true
        startClock()
    }

    func pause() {
        isPlaying = false
        stopClock()
    }

    func seek(to time: TimeInterval) {
        guard current != nil else { return }
        currentTime = min(max(0, time), max(0, duration - 0.05))
    }

    /// 1× → ½× → ¼× → 1×.
    func cycleRate() {
        if rate == 1 {
            rate = 0.5
        } else if rate == 0.5 {
            rate = 0.25
        } else {
            rate = 1
        }
    }

    var rateLabel: String {
        if rate == 1 { return "1×" } else if rate == 0.5 { return "½×" } else { return "¼×" }
    }

    // MARK: - Loading

    private func loadCurrent(autoplay: Bool) {
        guard queue.indices.contains(queueIndex) else { return }
        let track = queue[queueIndex]
        current = track
        duration = track.duration
        currentTime = 0
        if autoplay {
            isPlaying = true
            startClock()
        } else {
            isPlaying = false
            stopClock()
        }
    }

    private func advance(by delta: Int) {
        guard !queue.isEmpty else { return }
        var nextIndex = queueIndex + delta
        if nextIndex >= queue.count { nextIndex = repeatMode == .all ? 0 : queue.count - 1 }
        if nextIndex < 0 { nextIndex = 0 }
        queueIndex = nextIndex
        loadCurrent(autoplay: true)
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
    }

    private func stopClock() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let delta = now - lastTick
        lastTick = now

        guard isPlaying else { return }
        let next = currentTime + delta * rate
        if next >= duration {
            switch repeatMode {
            case .one:
                currentTime = 0
            case .all:
                advance(by: 1)
            case .off:
                if queueIndex + 1 < queue.count {
                    advance(by: 1)
                } else {
                    currentTime = duration
                    pause()
                }
            }
        } else {
            currentTime = next
        }
    }
}

// MARK: - Focus

/// The line being sung, lab edition — untimed lyrics never produce an index,
/// so nothing highlights and nothing scrolls. By design.
func labFocusLineIndex(player: LabPlayer, document: LyricLabDocument) -> Int? {
    guard document.isSynced else { return nil }
    return LyricParser.activeIndex(lyrics: document.displayLines, time: player.currentTime)
}

// MARK: - Fixtures

/// Synthetic metadata for the lab. No files, no audio — the transport is
/// silent — and the readouts are lab fixtures, honestly labelled as such.
enum LabFixtures {
    static let tracks: [Track] = [signalDrift, tinLight, paperStatic]

    private static let signalDrift = Track(
        url: URL(fileURLWithPath: "/lab/signal-drift.flac"),
        title: "Signal Drift",
        artist: "Halogen",
        album: "Artifact",
        duration: 252,
        sampleRate: 96_000,
        bitDepth: 24,
        bitrateKbps: 2_304,
        format: "FLAC",
        artworkData: nil,
        sizeBytes: 0
    )

    private static let tinLight = Track(
        url: URL(fileURLWithPath: "/lab/tin-light.m4a"),
        title: "Tin Light",
        artist: "Halogen",
        album: "Artifact",
        duration: 216,
        sampleRate: 44_100,
        bitDepth: 16,
        bitrateKbps: 900,
        format: "ALAC",
        artworkData: nil,
        sizeBytes: 0
    )

    private static let paperStatic = Track(
        url: URL(fileURLWithPath: "/lab/paper-static.mp3"),
        title: "Paper Static",
        artist: "Marrow FM",
        album: "Wideband",
        duration: 178,
        sampleRate: 44_100,
        bitDepth: 0,
        bitrateKbps: 320,
        format: "MP3",
        artworkData: nil,
        sizeBytes: 0
    )

    /// An original lab-authored verse, pre-stamped, so the display screen
    /// works before anything is authored. Nothing borrowed, nothing sampled.
    static let sampleLyrics = """
    [ti:Signal Drift]
    [ar:Halogen]
    [by:Lyric Lab]

    [00:12.30]Copper light on the morning line
    [00:16.40]A dial breathing slow
    [00:20.50]You said the noise was mine to keep
    [00:25.10]So I kept it low

    [00:33.80]Signal drift, a satellite
    [00:38.20]Holding one note down
    [00:42.90]Every station lands at once
    [00:47.40]When nothing makes a sound

    [01:01.00]Tape hiss as a lullaby
    [01:05.60]Floor hum as a floor
    [01:10.20]We tuned the room until the room
    [01:14.80]Became a kind of door

    [01:52.00]Signal drift, a satellite
    [01:56.40]Holding one note down
    [02:01.00]Every station lands at once
    [02:05.50]When nothing makes a sound

    [02:39.00]Keep the last frequency warm
    [02:43.60]Keep the last meter red
    [02:48.20]If the drift comes back tomorrow
    [02:52.60]We will drift along instead
    """
}
