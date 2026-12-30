import Foundation
import QuartzCore

/// The time from a listener's tap to a song being ready to play, for every source, in the trace.
///
/// A tap is logged where the listener's choice is made, before any resolving:
/// `RemoteAutoplay.play` and `begin` (streamed songs, from every source), and `LocalPlayer.play` or
/// `playAll` for songs already on the device. The timer stops where the song is ready to play,
/// whichever way it was loaded: the engine, the streaming player, or the fallback player.
///
/// Lines in the exported log (prefix "load"):
///   load tap <title>
///   load ready <ms> ms <title> via <source>
///   load failed over at <ms> ms <title>: <reason>   (a saved copy is played next; the timer keeps running)
enum SongLoadLog {
    private static let lock = NSLock()
    private static var pending: (title: String, tapped: CFTimeInterval)?
    /// Which YouTube client answered for a video id, e.g. "BitChord visionos" or "YouTube ios".
    /// Written by the resolver and read when the song is ready.
    private static var answers: [String: String] = [:]

    /// The listener chose a song. Replaces any song still loading.
    static func tapped(_ title: String) {
        lock.lock()
        pending = (title, CACurrentMediaTime())
        lock.unlock()
        Trace.mark("load tap \(title.prefix(30))")
    }

    /// The player was asked to play a song. Keeps an earlier tap of the same song, so a song that was
    /// resolved after its tap is not timed from the moment it was handed over.
    static func tappedIfIdle(_ title: String) {
        lock.lock()
        let idle = pending?.title != title
        if idle { pending = (title, CACurrentMediaTime()) }
        lock.unlock()
        if idle { Trace.mark("load tap \(title.prefix(30))") }
    }

    /// The resolver's answer for a video id. The last answer wins.
    static func answered(videoID: String, source: String) {
        lock.lock()
        answers[videoID] = source
        lock.unlock()
    }

    /// The song can start. Ends the timer if it is the song that was tapped.
    static func ready(_ track: Track) {
        lock.lock()
        guard let tap = pending, tap.title == track.title else { lock.unlock(); return }
        pending = nil
        let answer = answers[track.videoID ?? ""]
        lock.unlock()
        let ms = Int((CACurrentMediaTime() - tap.tapped) * 1000)
        Trace.mark("load ready \(ms) ms \(track.title.prefix(30)) via \(sourceName(for: track, answer: answer))")
    }

    /// The streamed copy would not play; a saved copy is played instead. The timer keeps running.
    static func failedOver(_ track: Track, reason: String) {
        lock.lock()
        let tap = pending
        lock.unlock()
        guard let tap, tap.title == track.title else { return }
        let ms = Int((CACurrentMediaTime() - tap.tapped) * 1000)
        Trace.mark("load failed over at \(ms) ms \(track.title.prefix(30)): \(reason.prefix(40))")
    }

    private static func sourceName(for track: Track, answer: String?) -> String {
        if let key = track.streamKey {
            if key.hasPrefix("stream:addon:") { return "add-on" }
            if key.hasPrefix("stream:saavn:") { return "JioSaavn" }
        }
        if track.url.isFileURL { return "saved file" }
        return answer ?? "YouTube"
    }
}
