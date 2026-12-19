import Foundation
import QuartzCore

/// What plays after the track you picked: YouTube Music decides, JioSaavn plays.
///
/// This is the split BitChord uses. The audio comes from a scraper, but the
/// **order** does not — it is YouTube Music's own radio queue, so the next track
/// is the one the service would have played rather than a guess of ours. The two
/// halves are joined here: `InnerTube` names the queue, `StreamCache` resolves
/// each name into a file the engine already knows how to play.
///
/// One track is resolved ahead of playback. Resolution is a source match plus a
/// download, so it happens *while* the current track plays — which is the whole
/// difference between "next" being instant and "next" being a spinner.
@MainActor
final class RemoteAutoplay: ObservableObject {
    static let shared = RemoteAutoplay()

    /// YouTube Music's queue for the last seed, in order, not yet resolved.
    private var upNext: [RemoteTrack] = []
    /// Which remote track each resolved file came from. The engine only knows
    /// file paths, so this is how a started track is traced back to the service.
    private var origin: [String: RemoteTrack] = [:]
    /// Every video id this chain has already handled, so a radio that repeats
    /// itself cannot loop forever.
    private var tried: Set<String> = []
    private var busy = false

    private init() {}

    /// Plays a remote track, then primes the one after it.
    func begin(_ remote: RemoteTrack, player: LocalPlayer) async {
        upNext = []
        tried = [remote.id]
        let began = CACurrentMediaTime()

        guard let track = await StreamCache.shared.track(for: remote) else {
            player.abortPreparation(StreamCache.shared.lastError ?? "Could not load \(remote.title).")
            return
        }
        origin[track.id] = remote
        Trace.mark(String(format: "remote.ready %.0f ms", (CACurrentMediaTime() - began) * 1000))
        player.play(track, in: [track])

        await prime(after: remote, player: player)
    }

    /// Called whenever a track starts. If it came from this chain, the following
    /// one is resolved now, so a queue never runs dry at a track boundary.
    func trackStarted(_ track: Track, player: LocalPlayer) {
        guard let remote = origin[track.id] else { return }
        Task { await self.prime(after: remote, player: player) }
    }

    @discardableResult
    private func prime(after remote: RemoteTrack, player: LocalPlayer) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }

        if upNext.isEmpty {
            do {
                upNext = try await InnerTube.nextUp(videoID: remote.id, limit: 20)
                Trace.mark("upnext \(upNext.count) for \(remote.title.prefix(18))")
            } catch {
                Trace.mark("upnext failed: \(error.localizedDescription.prefix(30))")
                return false
            }
        }

        // A name can fail to resolve — no JioSaavn match, a dead stream, a
        // download that 404s. Try the next name rather than stopping the music.
        while !upNext.isEmpty {
            let candidate = upNext.removeFirst()
            guard !tried.contains(candidate.id) else { continue }
            tried.insert(candidate.id)

            if let track = await StreamCache.shared.track(for: candidate) {
                origin[track.id] = candidate
                keepOriginSmall()
                player.playNext(track)
                Trace.mark("upnext ready: \(candidate.title.prefix(22))")
                return true
            }
            Trace.mark("upnext skipped: \(candidate.title.prefix(22))")
        }
        return false
    }

    /// The map only needs to hold the current track and its successor; without
    /// this it would grow by one entry per song for the life of the app.
    private func keepOriginSmall() {
        guard origin.count > 40 else { return }
        let newest = origin.suffix(10)
        origin = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
    }
}
