import Foundation

/// The official cover for a YouTube Music song.
///
/// Every artist has an automatic "Artist - Topic" channel, and its releases carry the album cover.
/// A music-video thumbnail is a frame of the clip, so it is used only when no official cover can be
/// found. A result counts only when its title and artist match and its picture is not a video frame.
///
/// Runs as an actor, one lookup at a time, off the main thread. Looking up a whole artist page at once
/// used to run on the main thread and stalled the app while a song was starting.
actor TopicArtwork {
    static let shared = TopicArtwork()

    /// Remembered per song, found or not, so a song is looked up once per launch.
    private var cache: [String: URL] = [:]
    private var misses: Set<String> = []
    private var running = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// The official cover for a song, or `fallback` when there is none.
    static func url(title: String, artist: String, fallback: URL?) async -> URL? {
        await shared.resolve(title: title, artist: artist, fallback: fallback)
    }

    private func resolve(title: String, artist: String, fallback: URL?) async -> URL? {
        let key = Self.normalise(title) + "|" + Self.normalise(artist)
        if let hit = cache[key] { return hit }
        if misses.contains(key) { return fallback }

        await acquire()
        defer { release() }
        if let hit = cache[key] { return hit }

        if let found = await lookup(title: title, artist: artist) {
            cache[key] = found
            return found
        }
        misses.insert(key)
        return fallback
    }

    private func lookup(title: String, artist: String) async -> URL? {
        let wantedTitle = Self.normalise(title)
        let wantedArtist = Self.normalise(artist)
        guard !wantedTitle.isEmpty, !wantedArtist.isEmpty else { return nil }
        guard let results = try? await InnerTube.search("\(title) \(artist)", limit: 10) else {
            Trace.mark("topic: search failed for \(title.prefix(18))")
            return nil
        }
        for result in results {
            guard Self.normalise(result.title) == wantedTitle,
                  Self.normalise(result.artist).contains(wantedArtist),
                  let art = result.artworkURL,
                  art.host?.contains("ytimg") != true
            else { continue }
            Trace.mark("topic: official cover for \(title.prefix(18))")
            return art
        }
        Trace.mark("topic: none for \(title.prefix(18)), using the video frame")
        return nil
    }

    // One lookup at a time: a list of songs is looked up in turn, not all at once.
    private func acquire() async {
        if !running {
            running = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty {
            running = false
        } else {
            waiters.removeFirst().resume()
        }
    }

    private static func normalise(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }
}
