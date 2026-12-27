import Foundation

/// Lyrics from the network, for tracks the filesystem cannot answer for.
///
/// The chosen source answers; Auto tries BetterLyrics first (word-timed, as Metrolist does), then
/// LRCLIB, then SimpMusic and Limusic, which need the YouTube video id and so are skipped for a
/// file that never came from YouTube Music.
///
/// LRCLIB: free, no key, community-run, and it returns `[mm:ss.xx]` lines
/// — exactly the format `LyricParser` already reads. Both BitChord and Crest
/// lean on it for the same reason.
///
/// The order matters: an exact `get` keyed on artist + title + duration, then a
/// fuzzy `search`, because catalogue titles carry "(From ...)" and
/// "| Official Video" noise the exact endpoint will never match.
/// What the pen shows for the song playing: which sources were checked for it, and which had it.
/// A source checked and not found is greyed out.
final class LyricsRace: ObservableObject {
    static let shared = LyricsRace()

    @Published private(set) var songID: String?
    @Published private(set) var checked: [OnlineLyricsProvider: Bool] = [:]

    private init() {}

    func begin(_ id: String) {
        songID = id
        checked = [:]
    }

    func record(_ provider: OnlineLyricsProvider, found: Bool, for id: String) {
        guard songID == id else { return }
        checked[provider] = found
    }
}

enum RemoteLyrics {
    /// LRCLIB asks callers to identify themselves.
    private static let userAgent = "Prism/1.0 (personal use; github.com/w4ylit/prisim27)"
    private static let base = "https://lrclib.net/api"
    private static let deadline: TimeInterval = 12

    /// The lyrics for a song. A song found before is read from the cache; a miss is not kept.
    static func fetch(
        title: String,
        artist: String,
        album: String,
        duration: TimeInterval,
        videoID: String? = nil,
        provider: OnlineLyricsProvider = .auto
    ) async -> LyricsDocument? {
        let key = LyricsCache.key(
            provider: provider, title: title, artist: artist, album: album, duration: duration, videoID: videoID
        )
        if let kept = await LyricsCache.shared.lookup(key) {
            return kept
        }
        let found = await fetchFromSource(
            title: title, artist: artist, album: album, duration: duration, videoID: videoID, provider: provider
        )
        if let found {
            await LyricsCache.shared.store(found, key: key)
        }
        return found
    }

    /// Every source at once. The first one with lyrics goes to `onFound` straight away, and the rest
    /// are still waited for. Each source reports whether it had the song (`onChecked`), so the pen can
    /// grey out the ones that did not. A source that needs a YouTube video id is not asked without one.
    static func race(
        title: String,
        artist: String,
        album: String,
        duration: TimeInterval,
        videoID: String?,
        exclude: OnlineLyricsProvider? = nil,
        onFound: @escaping (LyricsDocument) -> Void,
        onChecked: @escaping (OnlineLyricsProvider, Bool) -> Void
    ) async {
        // `exclude` is a source already asked (the one the owner picked, which failed).
        let sources = OnlineLyricsProvider.allCases.filter { $0 != .auto && $0 != exclude }
        await withTaskGroup(of: (OnlineLyricsProvider, LyricsDocument?).self) { group in
            for source in sources {
                let needsVideo = source == .simpMusic || source == .limusic || source == .youTubeMusic
                if needsVideo && videoID == nil {
                    onChecked(source, false)
                    continue
                }
                group.addTask {
                    let document = await RemoteLyrics.fetch(
                        title: title,
                        artist: artist,
                        album: album,
                        duration: duration,
                        videoID: videoID,
                        provider: source
                    )
                    return (source, document)
                }
            }
            var found = false
            for await (source, document) in group {
                onChecked(source, document != nil)
                if let document, !found {
                    found = true
                    onFound(document)
                }
            }
        }
    }

    private static func fetchFromSource(
        title: String,
        artist: String,
        album: String,
        duration: TimeInterval,
        videoID: String? = nil,
        provider: OnlineLyricsProvider = .auto
    ) async -> LyricsDocument? {
        switch provider {
        case .betterLyrics:
            return await BetterLyricsSource.fetch(title: title, artist: artist, album: album, duration: duration)
        case .lrclib:
            return await lrclib(title: title, artist: artist, duration: duration)
        case .simpMusic:
            guard let videoID else { return nil }
            return await SimpMusicLyrics.fetch(videoID: videoID, duration: duration)
        case .limusic:
            guard let videoID else { return nil }
            return await LimusicLyrics.fetch(videoID: videoID)
        case .youTubeMusic:
            guard let videoID else { return nil }
            return await TropSources.youTubeMusic(videoID: videoID)
        case .lrcRed:
            return await TropSources.lrcRed(title: title, artist: artist, duration: duration)
        case .unison:
            return await TropSources.unison(title: title, artist: artist, album: album, duration: duration, videoID: videoID)
        case .paxsenix:
            return await TropPaxsenix.lyrics(title: title, artist: artist)
        case .musixmatch:
            return await TropMusixmatch.lyrics(title: title, artist: artist, album: album, duration: duration)
        case .netease:
            return await TropNetease.lyrics(title: title, artist: artist, album: album, duration: duration)
        case .kugou:
            return await TropKugou.lyrics(title: title, artist: artist, album: album, duration: duration)
        case .genius:
            return await TropGenius.lyrics(title: title, artist: artist)
        case .lyricsPlus:
            return await LyricsPlusSource.fetch(title: title, artist: artist, duration: duration)
        case .auto:
            // The order is the one set in Settings > Lyrics. The video-keyed sources are skipped
            // for a song that has no video id, as they always were.
            for source in LyricsAutoOrder.shared.order {
                switch source {
                case .betterLyrics:
                    if let document = await BetterLyricsSource.fetch(title: title, artist: artist, album: album, duration: duration) {
                        return document
                    }
                case .lrclib:
                    if let document = await lrclib(title: title, artist: artist, duration: duration) {
                        return document
                    }
                case .simpMusic:
                    if let videoID = videoID, let document = await SimpMusicLyrics.fetch(videoID: videoID, duration: duration) {
                        return document
                    }
                case .limusic:
                    if let videoID = videoID, let document = await LimusicLyrics.fetch(videoID: videoID) {
                        return document
                    }
                default:
                    continue
                }
            }
            return nil
        }
    }

    private static func lrclib(title: String, artist: String, duration: TimeInterval) async -> LyricsDocument? {
        let cleanTitle = clean(title)
        let cleanArtist = clean(artist)
        guard !cleanTitle.isEmpty else { return nil }
        let seconds = Int(duration.rounded())

        if let body = await get(exactURL(title: cleanTitle, artist: cleanArtist, seconds: seconds)),
           let text = syncedLyrics(inExact: body),
           var document = makeDocument(text) {
            let named = names(in: body)
            document.album = named.album
            document.artist = named.artist
            return document
        }
        if let body = await get(searchURL(title: cleanTitle, artist: cleanArtist)),
           let match = bestSearchMatch(in: body, seconds: seconds),
           var document = makeDocument(match.text) {
            document.album = match.album
            document.artist = match.artist
            return document
        }
        return nil
    }

    // MARK: - Requests

    private static func exactURL(title: String, artist: String, seconds: Int) -> URL? {
        var components = URLComponents(string: base + "/get")
        components?.queryItems = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "duration", value: String(seconds)),
        ]
        return components?.url
    }

    private static func searchURL(title: String, artist: String) -> URL? {
        var components = URLComponents(string: base + "/search")
        components?.queryItems = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
        ]
        return components?.url
    }

    static func get(_ url: URL?, agent: String = userAgent) async -> Data? {
        guard let url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = deadline
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return nil }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard status == 200 else { return nil }
        return data
    }

    // MARK: - Parsing

    static func syncedLyrics(inExact body: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        return nonEmpty(object["syncedLyrics"] as? String)
    }

    /// The album and artist an LRCLIB record names. Empty strings are read as nil.
    static func names(in body: Data) -> (album: String?, artist: String?) {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return (nil, nil) }
        return (nonEmpty(object["albumName"] as? String), nonEmpty(object["artistName"] as? String))
    }

    /// The same choice as `bestSearchHit`, with the album and artist of the hit it picks.
    static func bestSearchMatch(in body: Data, seconds: Int) -> (text: String, album: String?, artist: String?)? {
        guard let hits = try? JSONSerialization.jsonObject(with: body) as? [[String: Any]] else { return nil }
        let usable = hits.compactMap { hit -> (text: String, album: String?, artist: String?, delta: Int)? in
            guard let text = nonEmpty(hit["syncedLyrics"] as? String) else { return nil }
            let length = (hit["duration"] as? Double) ?? Double(hit["duration"] as? Int ?? 0)
            return (text, nonEmpty(hit["albumName"] as? String), nonEmpty(hit["artistName"] as? String),
                    abs(Int(length.rounded()) - seconds))
        }
        guard let best = usable.min(by: { $0.delta < $1.delta }) else { return nil }
        return (best.text, best.album, best.artist)
    }

    /// Picks the hit whose length is closest to the audio we are playing: the
    /// same song in a different edit would drift out of sync within a verse.
    static func bestSearchHit(in body: Data, seconds: Int) -> String? {
        guard let hits = try? JSONSerialization.jsonObject(with: body) as? [[String: Any]] else { return nil }
        let usable = hits.compactMap { hit -> (text: String, delta: Int)? in
            guard let text = nonEmpty(hit["syncedLyrics"] as? String) else { return nil }
            let length = (hit["duration"] as? Double) ?? Double(hit["duration"] as? Int ?? 0)
            return (text, abs(Int(length.rounded()) - seconds))
        }
        return usable.min { $0.delta < $1.delta }?.text
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    static func makeDocument(_ text: String, source: LyricsDocument.Source = .remote) -> LyricsDocument? {
        let lines = LyricParser.parseLRC(text)
        guard !lines.isEmpty else { return nil }
        // Only line-synced text is worth showing: unsynced lyrics cannot follow
        // the audio, and the panel would sit still and look broken.
        guard lines.contains(where: { $0.isTimed }) else { return nil }
        return LyricsDocument(lines: lines, source: source)
    }

    /// Strips the bracketed qualifiers and the marketing words a catalogue
    /// title picks up, so the exact endpoint has a chance.
    static func clean(_ text: String) -> String {
        var result = text
        while let open = result.firstIndex(of: "("), let close = result[open...].firstIndex(of: ")") {
            result.removeSubrange(open...close)
        }
        while let open = result.firstIndex(of: "["), let close = result[open...].firstIndex(of: "]") {
            result.removeSubrange(open...close)
        }
        for word in ["official video", "official audio", "lyric video", "lyrics", "remastered", "hd", "hq"] {
            result = result.replacingOccurrences(of: word, with: "", options: .caseInsensitive)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
