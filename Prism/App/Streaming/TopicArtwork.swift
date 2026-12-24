import Foundation

/// The official cover for a YouTube Music song.
///
/// Every artist has an automatic "Artist - Topic" channel, and its releases carry the album cover.
/// A music-video thumbnail is a frame of the clip, so it is used only when no official cover can
/// be found. A result counts only when its title matches and its artist matches, and its picture
/// is not a video frame.
@MainActor
enum TopicArtwork {
    /// Remembered per song, found or not, so a song is looked up once per launch.
    private static var cache: [String: URL] = [:]
    private static var misses: Set<String> = []

    /// The official cover for a song, or `fallback` when there is none.
    static func url(title: String, artist: String, fallback: URL?) async -> URL? {
        let key = normalise(title) + "|" + normalise(artist)
        if let hit = cache[key] { return hit }
        if misses.contains(key) { return fallback }
        if let found = await lookup(title: title, artist: artist, key: key) {
            cache[key] = found
            return found
        }
        misses.insert(key)
        return fallback
    }

    private static func lookup(title: String, artist: String, key: String) async -> URL? {
        let wantedTitle = normalise(title)
        let wantedArtist = normalise(artist)
        guard !wantedTitle.isEmpty, !wantedArtist.isEmpty else { return nil }
        guard let results = try? await InnerTube.search("\(title) \(artist)", limit: 10) else {
            Trace.mark("topic: search failed for \(title.prefix(18))")
            return nil
        }
        for result in results {
            guard normalise(result.title) == wantedTitle,
                  normalise(result.artist).contains(wantedArtist),
                  let art = result.artworkURL,
                  art.host?.contains("ytimg") != true
            else { continue }
            Trace.mark("topic: official cover for \(title.prefix(18))")
            return art
        }
        Trace.mark("topic: none for \(title.prefix(18)), using the video frame")
        return nil
    }

    private static func normalise(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }
}
