import Foundation
import QuartzCore

/// What plays after the track you picked: YouTube Music decides, JioSaavn plays.
///
/// This is the split BitChord uses. The audio comes from a scraper, but the
/// **order** is not invented — it is YouTube Music's own radio queue, so the next
/// track is the one the service would have played rather than a guess of ours.
///
/// The queue holds YouTube Music's names as `prism-pending` entries and the engine
/// resolves each one as it reaches it (see `LocalPlayer.resolvePending`). That is
/// what makes the queue screen worth looking at: it lists the service's actual
/// up-next, not one track we happened to fetch.
///
/// One fetch is kept ahead of playback, so the moment a track ends its successor
/// is usually already on disk and the boundary costs nothing.
@MainActor
final class RemoteAutoplay: ObservableObject {
    static let shared = RemoteAutoplay()

    /// The YouTube Music entry behind each placeholder id.
    private var named: [String: RemoteTrack] = [:]
    /// Which remote entry a resolved file came from — the chain's way back.
    private var origin: [String: RemoteTrack] = [:]

    /// The YouTube Music song a playing track came from, if it came from one.
    func remote(forTrack id: String) -> RemoteTrack? { origin[id] }

    /// The placeholder for a catalogue song, with its name remembered so the engine can resolve it
    /// when it reaches it. A song queued from a menu needs this; without it the queue stays silent.
    func register(_ remote: RemoteTrack) -> Track {
        let placeholder = StreamCache.shared.placeholder(for: remote)
        named[placeholder.id] = remote
        return placeholder
    }
    /// Audio already fetched, by video id.
    private var audio: [String: Track] = [:]
    /// Callers waiting on a fetch that is already in flight.
    private var waiters: [String: [(Track?) -> Void]] = [:]
    private var fetching: Set<String> = []
    /// Every video id already queued, so a radio that repeats cannot loop.
    private var seen: Set<String> = []
    /// Where the radio's next part is, when the queue has one to give.
    private var radioToken: String?
    /// Whether the queue can take more from the radio, and whether it is taking it now.
    @Published private(set) var canLoadMore = false
    @Published private(set) var isLoadingMore = false

    /// The one entry the listener actually pressed. Only its resolution may put the
    /// which-recording popup on screen: everything else here is prefetching, a queue filling,
    /// or the engine reaching the next name, and a question from any of those is an
    /// interruption nobody asked for.
    private var interactiveID: String?
    /// Bumped each time the listener starts a song. A load that finishes after a newer one has
    /// started belongs to a song nobody is listening to any more, so it must not play.
    private var session = 0

    /// How many names to add at a time, and how few may remain before topping up.
    private let runway = 6
    private let refillBelow = 3

    private init() {}

    /// Installs the seam the engine calls when it reaches a pending entry.
    private func installResolver(for player: LocalPlayer) {
        // The engine is not main-actor isolated and this class is, so the hop is
        // explicit rather than implied. Resolution is asynchronous anyway — the
        // engine answers by dispatching back to main.
        player.resolvePending = { placeholder, completion in
            Task { @MainActor in
                RemoteAutoplay.shared.resolve(placeholder, completion: completion)
            }
        }
        // A stream that will not play is saved and played from the saved copy.
        player.streamFallback = { [weak self] track, completion in
            Task { @MainActor in
                guard let self, let remote = self.origin[track.id] ?? self.named[track.id] else {
                    completion(nil)
                    return
                }
                completion(await StreamCache.shared.track(for: remote, forceDownload: true))
            }
        }
        // Mixed: save a streamed song in the background, and remove the copy once it has ended.
        player.cacheWhileStreaming = { [weak self] track in
            Task { @MainActor in
                guard let self, let remote = self.origin[track.id] ?? self.named[track.id] else { return }
                await StreamCache.shared.saveStreamedCopy(for: remote)
            }
        }
        player.discardCache = { [weak self] track in
            Task { @MainActor in
                guard let self, let remote = self.origin[track.id] ?? self.named[track.id] else { return }
                StreamCache.shared.discardCachedAudio(for: remote)
            }
        }
    }

    /// Plays a collection: the tapped row first, the rest as names the engine
    /// resolves as it reaches them. A home card or a playlist hands over this way.
    func play(_ remotes: [RemoteTrack], startingAt index: Int, player: LocalPlayer) async {
        guard remotes.indices.contains(index) else { return }
        SongLoadLog.tapped(remotes[index].title)
        session &+= 1
        installResolver(for: player)

        // The whole queue's covers, before the queue is even drawn: a list of grey squares
        // that fills in one row at a time is worse than the same list filling in at once.
        CoverPriority.resetQueue()
        // The tapped song's cover first. The rest of the queue's covers wait a few seconds: the cover search
        // runs one at a time, and a queue's worth of searches ahead of it held the song's own cover back.
        let base = CoverPriority.reserve(remotes.count)
        StreamCache.shared.prefetchArtwork(for: remotes[index], order: base + index)
        let queued = session
        Task {
            try? await Task.sleep(nanoseconds: Self.queueCoversDelay)
            guard queued == self.session else { return }
            for (offset, remote) in remotes.enumerated() where offset != index {
                StreamCache.shared.prefetchArtwork(for: remote, order: base + offset)
            }
        }
        let placeholders = remotes.map { StreamCache.shared.placeholder(for: $0) }
        for (remote, placeholder) in zip(remotes, placeholders) {
            named[placeholder.id] = remote
            origin[placeholder.id] = remote
            seen.insert(remote.id)
        }
        Trace.mark("remote.collection \(remotes.count) from \(index)")

        let start = placeholders[index]
        interactiveID = remotes[index].id
        player.prepare(start)
        player.play(start, in: placeholders)
        await topUp(after: remotes[index], player: player)
    }

    /// Plays a remote track and fills the queue with what YouTube Music says is next.
    func begin(_ remote: RemoteTrack, player: LocalPlayer) async {
        SongLoadLog.tapped(remote.title)
        session &+= 1
        let mine = session
        seen = [remote.id]
        named = [:]
        radioToken = nil
        canLoadMore = false
        let began = CACurrentMediaTime()

        installResolver(for: player)
        CoverPriority.resetQueue()
        StreamCache.shared.prefetchArtwork(for: remote)

        interactiveID = remote.id
        let loaded = await StreamCache.shared.track(for: remote, choosing: true)
        guard mine == session else {
            // The listener has chosen another song meanwhile. This one is kept for later, but never played.
            if let loaded {
                audio[remote.id] = loaded
                origin[loaded.id] = remote
            }
            Trace.mark("stale load not played: \(remote.title.prefix(18))")
            return
        }
        guard let track = loaded else {
            player.abortPreparation(StreamCache.shared.lastError ?? "Could not load \(remote.title).")
            return
        }
        origin[track.id] = remote
        audio[remote.id] = track
        Trace.mark(String(format: "remote.ready %.0f ms", (CACurrentMediaTime() - began) * 1000))
        player.play(track, in: [track])
        await topUp(after: remote, player: player)
    }

    /// How long after a track starts before the next ones are looked up and downloaded. Doing it
    /// at once ran the add-on search, the queue fetch and the next download on top of the song that
    /// had just started, and the listener heard it stop until a rewind.
    private static let runwayDelay: UInt64 = 35_000_000_000
    /// How long after a song starts its successor is resolved. BitChord warms the next track after 2 s.
    private static let prefetchDelay: UInt64 = 3_000_000_000
    /// How long a queue's covers wait after the tapped song's, so they do not hold up that song's cover.
    private static let queueCoversDelay: UInt64 = 3_000_000_000

    /// Called whenever a track starts: keep the runway full, once the track has been playing a while.
    func trackStarted(_ track: Track, player: LocalPlayer) {
        guard let remote = origin[track.id] else { return }
        let mine = session
        Task {
            // The next song's address is resolved early, so it is ready when this one ends. It used to wait
            // for the runway, which left a short song's successor unresolved at the boundary.
            try? await Task.sleep(nanoseconds: Self.prefetchDelay)
            guard mine == self.session else { return }
            self.prefetch(player: player)
            try? await Task.sleep(nanoseconds: Self.runwayDelay)
            guard mine == self.session else { return }
            await self.topUp(after: remote, player: player)
            self.prefetch(player: player)
        }
    }

    // MARK: - Resolving a name into audio

    /// Called by the engine for the entry it has just reached.
    func resolve(_ placeholder: Track, completion: @escaping (Track?) -> Void) {
        guard let remote = named[placeholder.id] ?? origin[placeholder.id] else {
            completion(nil)
            return
        }
        if let ready = audio[remote.id] {
            completion(ready)
            return
        }

        waiters[remote.id, default: []].append(completion)
        guard !fetching.contains(remote.id) else { return }
        fetching.insert(remote.id)

        Task {
            let asking = interactiveID == remote.id
            // Answered before the fetch starts: the next entry in the queue has not been
            // pressed by anybody, whatever happens to this one.
            if asking { interactiveID = nil }
            let track = await StreamCache.shared.track(for: remote, choosing: asking)
            self.finish(remote: remote, track: track)
        }
    }

    private func finish(remote: RemoteTrack, track: Track?) {
        fetching.remove(remote.id)
        if let track {
            audio[remote.id] = track
            origin[track.id] = remote
        }
        let waiting = waiters.removeValue(forKey: remote.id) ?? []
        Trace.mark(track == nil
            ? "pending failed: \(remote.title.prefix(20))"
            : "pending ready: \(remote.title.prefix(20))")
        for completion in waiting { completion(track) }
        trimMemory()
    }

    /// Fetch the entry the queue will reach next, while the current one plays.
    private func prefetch(player: LocalPlayer) {
        guard let next = player.upNext.first(where: { LocalPlayer.isPending($0) }) else { return }
        resolve(next) { _ in }
    }

    // MARK: - Filling the queue

    private func topUp(after remote: RemoteTrack, player: LocalPlayer) async {
        let mine = session
        let remaining = player.upNext.filter { LocalPlayer.isPending($0) }.count
        guard remaining < refillBelow else {
            prefetch(player: player)
            return
        }

        do {
            let answer = try await InnerTube.nextUpResponse(videoID: remote.id, limit: 20)
            // A newer song started while this list was on its way: its queue is not this one.
            guard mine == session else { return }
            let list = answer.tracks
            Trace.mark("upnext \(list.count) for \(remote.title.prefix(18)) \(YouTubeAuth.isSignedIn ? "account" : "signed out")")
            // The radio is the account's own, so its like states are the account's: they replace
            // whatever this phone guessed, except a rating whose push is still on its way.
            TrackRatings.adopt(YouTubeLikes.votes(in: answer.json, defaultVideo: remote.id))
            radioToken = InnerTube.radioContinuation(in: answer.json)
            canLoadMore = radioToken != nil
            StreamCache.shared.prefetchArtwork(for: list)
            var added = 0
            for candidate in list where !seen.contains(candidate.id) {
                seen.insert(candidate.id)
                let placeholder = StreamCache.shared.placeholder(for: candidate)
                named[placeholder.id] = candidate
                origin[placeholder.id] = candidate
                player.enqueue([placeholder])
                added += 1
                if added >= runway { break }
            }
            if added == 0 { Trace.mark("upnext empty for \(remote.title.prefix(18))") }
        } catch {
            Trace.mark("upnext failed: \(error.localizedDescription.prefix(28))")
        }
        prefetch(player: player)
    }

    /// Adds the radio's next part to the end of the queue. Called when the listener reaches the bottom
    /// of the queue, or taps Load more. One request at a time; a failure leaves the token, so it can
    /// be asked again.
    func loadMore(player: LocalPlayer) async {
        guard !isLoadingMore, let token = radioToken else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let answer = try await InnerTube.radioPage(continuation: token, limit: 20)
            StreamCache.shared.prefetchArtwork(for: answer.tracks)
            var added = 0
            for candidate in answer.tracks where !seen.contains(candidate.id) {
                seen.insert(candidate.id)
                let placeholder = StreamCache.shared.placeholder(for: candidate)
                named[placeholder.id] = candidate
                origin[placeholder.id] = candidate
                player.enqueue([placeholder])
                added += 1
            }
            radioToken = InnerTube.radioContinuation(in: answer.json)
            canLoadMore = radioToken != nil
            Trace.mark("queue more: \(added) added")
            prefetch(player: player)
        } catch {
            Trace.mark("queue more failed: \(error.localizedDescription.prefix(40))")
        }
    }

    /// Fetched audio and name maps only need the tracks near the playhead.
    private func trimMemory() {
        if audio.count > 30 { audio.removeAll() }
        if named.count > 60 { named.removeAll() }
        if origin.count > 120 { origin.removeAll() }
    }
}
