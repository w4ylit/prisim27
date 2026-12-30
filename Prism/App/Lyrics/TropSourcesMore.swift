import Foundation

// More lyrics sources ported from Trop (GPL-3.0): Paxsenix (Apple Music's catalogue, then the lyric
// services it links to) and Musixmatch (its guest API). Matching is `TropLyricsMatching`, parsing is
// `TropSources.parseAny`, and the output is Prism's `LyricsDocument`.

/// Requests for the Trop-derived sources: no cookies (a stored cookie made Netease return other songs
/// in Trop), no URL cache, and a short deadline.
enum TropHTTP {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 12
        return URLSession(configuration: config)
    }()

    /// The status and body of a request, or nil when it could not be sent at all.
    static func send(_ request: URLRequest) async -> (status: Int, data: Data)? {
        guard let result = try? await session.data(for: request) else { return nil }
        let (data, response) = result
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    /// A JSON object from a 200 response.
    static func json(_ request: URLRequest) async -> [String: Any]? {
        guard let reply = await send(request), reply.status == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: reply.data) as? [String: Any]
    }

    /// The body as text from a 200 response.
    static func text(_ url: URL) async -> String? {
        guard let reply = await send(URLRequest(url: url)), reply.status == 200 else { return nil }
        return String(data: reply.data, encoding: .utf8)
    }

    static func document(_ lines: [LyricLine], source: LyricsDocument.Source) -> LyricsDocument? {
        lines.isEmpty ? nil : LyricsDocument(lines: lines, source: source)
    }
}

// MARK: - Paxsenix

enum TropPaxsenix {
    private static let tokenTTL: TimeInterval = 6 * 60 * 60
    /// Apple Music's web token, read from its own site and kept for six hours, as Trop kept it.
    private static var cachedToken: (value: String, fetchedAt: Date)?

    static func lyrics(title: String, artist: String) async -> LyricsDocument? {
        guard let token = await appleToken() else { return nil }
        var found = await search(title: title, artist: artist, token: token)
        if found == nil {
            // The token may have gone stale: drop it and ask once more.
            cachedToken = nil
            guard let fresh = await appleToken() else { return nil }
            found = await search(title: title, artist: artist, token: fresh)
        }
        guard let root = found,
              let results = root["results"] as? [String: Any],
              let songs = results["songs"] as? [String: Any],
              let data = songs["data"] as? [[String: Any]],
              let resources = root["resources"] as? [String: Any],
              let resourceSongs = resources["songs"] as? [String: Any] else { return nil }

        for item in data {
            guard let id = item["id"] as? String,
                  let detail = resourceSongs[id] as? [String: Any],
                  let attributes = detail["attributes"] as? [String: Any],
                  let name = attributes["name"] as? String,
                  let artistName = attributes["artistName"] as? String,
                  TropLyricsMatching.titleMatches(title, name),
                  TropLyricsMatching.artistMatches(artist, artistName) else { continue }

            if let document = await paxsenixLyrics(id: id) { return document }
            if let isrc = attributes["isrc"] as? String, !isrc.isEmpty,
               let document = await lrcRedByISRC(isrc) { return document }
            let seconds = (attributes["durationInMillis"] as? Int).map { $0 / 1000 }
            if let document = await betterLyricsTTML(
                title: name,
                artist: artistName,
                album: attributes["albumName"] as? String,
                seconds: seconds
            ) { return document }
        }
        return nil
    }

    private static func appleToken() async -> String? {
        if let cached = cachedToken, Date().timeIntervalSince(cached.fetchedAt) < tokenTTL {
            return cached.value
        }
        guard let pageURL = URL(string: "https://beta.music.apple.com"),
              let page = await TropHTTP.text(pageURL),
              let script = page.range(of: #"/assets/index~[^/]+\.js"#, options: .regularExpression),
              let jsURL = URL(string: "https://beta.music.apple.com" + String(page[script])),
              let js = await TropHTTP.text(jsURL),
              let found = js.range(
                  of: #"eyJ[A-Za-z0-9\-_=]+\.[A-Za-z0-9\-_=]+\.[A-Za-z0-9\-_=]+"#,
                  options: .regularExpression
              )
        else { return nil }
        let token = String(js[found])
        cachedToken = (token, Date())
        return token
    }

    private static func search(title: String, artist: String, token: String) async -> [String: Any]? {
        var components = URLComponents(string: "https://amp-api.music.apple.com/v1/catalog/us/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: "\(title) \(artist)"),
            URLQueryItem(name: "types", value: "songs"),
            URLQueryItem(name: "limit", value: "25"),
            URLQueryItem(name: "platform", value: "web"),
            URLQueryItem(name: "format[resources]", value: "map"),
            URLQueryItem(name: "include[songs]", value: "artists"),
            URLQueryItem(name: "extend", value: "artistUrl")
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
        request.setValue("https://music.apple.com/", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        return await TropHTTP.json(request)
    }

    private static func paxsenixLyrics(id: String) async -> LyricsDocument? {
        var components = URLComponents(string: "https://lyrics.paxsenix.org/apple-music/lyrics")
        components?.queryItems = [URLQueryItem(name: "id", value: id), URLQueryItem(name: "ttml", value: "true")]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Metrolist", forHTTPHeaderField: "User-Agent")
        guard let reply = await TropHTTP.send(request), reply.status == 200 else { return nil }

        if let text = String(data: reply.data, encoding: .utf8),
           text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") {
            if let document = TropHTTP.document(TropSources.parseAny(text), source: .paxsenix) { return document }
        }
        if let json = try? JSONSerialization.jsonObject(with: reply.data) as? [String: Any] {
            for key in ["content", "ttml", "lyrics", "data", "plain", "elrc"] {
                if let raw = json[key] as? String,
                   let document = TropHTTP.document(TropSources.parseAny(raw), source: .paxsenix) {
                    return document
                }
            }
        }
        return nil
    }

    private static func lrcRedByISRC(_ isrc: String) async -> LyricsDocument? {
        guard let url = URL(string: "https://lrc.red/s/\(isrc).ttml"),
              let text = await TropHTTP.text(url) else { return nil }
        return TropHTTP.document(TropSources.parseAny(text), source: .lrcRed)
    }

    private static func betterLyricsTTML(title: String, artist: String, album: String?, seconds: Int?) async -> LyricsDocument? {
        var components = URLComponents(string: "https://lyrics-api.boidu.dev/getLyrics")
        components?.queryItems = [
            URLQueryItem(name: "s", value: title),
            URLQueryItem(name: "a", value: artist),
            URLQueryItem(name: "al", value: album),
            URLQueryItem(name: "d", value: seconds.map(String.init))
        ].filter { $0.value != nil }
        guard let url = components?.url,
              let json = await TropHTTP.json(URLRequest(url: url)),
              let ttml = json["ttml"] as? String else { return nil }
        return TropHTTP.document(TropSources.parseAny(ttml), source: .betterLyrics)
    }
}

// MARK: - Musixmatch

enum TropMusixmatch {
    private static let appVersion = "mac-ios-v2.0"
    /// The guest token, once fetched, is kept for the session.
    private static var guestToken: String?

    static func lyrics(title: String, artist: String, album: String?, duration: TimeInterval) async -> LyricsDocument? {
        guard let token = await token() else { return nil }
        let seconds = String(Int(duration))
        var components = URLComponents(string: "https://apic-appmobile.musixmatch.com/ws/1.1/macro.subtitles.get")
        components?.queryItems = [
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "namespace", value: "lyrics_richsynched"),
            URLQueryItem(name: "subtitle_format", value: "mxm"),
            URLQueryItem(name: "app_id", value: appVersion),
            URLQueryItem(name: "q_track", value: title),
            URLQueryItem(name: "q_artist", value: artist),
            URLQueryItem(name: "q_artists", value: artist),
            URLQueryItem(name: "q_album", value: album ?? ""),
            URLQueryItem(name: "q_duration", value: seconds),
            URLQueryItem(name: "f_subtitle_length", value: seconds),
            URLQueryItem(name: "usertoken", value: token),
            URLQueryItem(name: "part", value: "track_lyrics_translation_status,track_structure,track_performer_tagging")
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        applyHeaders(to: &request)
        guard let json = await TropHTTP.json(request), let lines = parse(json) else { return nil }
        return TropHTTP.document(lines, source: .musixmatch)
    }

    private static func token() async -> String? {
        if let guestToken { return guestToken }
        guard let url = URL(string: "https://apic-appmobile.musixmatch.com/ws/1.1/token.get?app_id=\(appVersion)&") else {
            return nil
        }
        var request = URLRequest(url: url)
        applyHeaders(to: &request)
        guard let json = await TropHTTP.json(request),
              let message = json["message"] as? [String: Any],
              let body = message["body"] as? [String: Any],
              let token = body["user_token"] as? String, !token.isEmpty else { return nil }
        guestToken = token
        return token
    }

    /// Timed subtitles first, then the plain lyrics. Nil when the answer has neither.
    private static func parse(_ json: [String: Any]) -> [LyricLine]? {
        guard let message = json["message"] as? [String: Any],
              let body = message["body"] as? [String: Any],
              let macro = body["macro_calls"] as? [String: Any],
              let matcher = macro["matcher.track.get"] as? [String: Any],
              let matcherMessage = matcher["message"] as? [String: Any],
              let header = matcherMessage["header"] as? [String: Any],
              (header["status_code"] as? Int) == 200 else { return nil }

        let matcherBody = matcherMessage["body"] as? [String: Any] ?? [:]
        let track = matcherBody["track"] as? [String: Any] ?? [:]
        if track["instrumental"] as? Bool == true {
            return [LyricLine(time: 0, text: "♪ Instrumental ♪", isTimed: false)]
        }

        let lyricsCall = macro["track.lyrics.get"] as? [String: Any]
        let lyricsBody = (lyricsCall?["message"] as? [String: Any])?["body"] as? [String: Any]
        let lyrics = lyricsBody?["lyrics"] as? [String: Any]
        if lyrics?["restricted"] as? Bool == true { return nil }

        if let subtitles = macro["track.subtitles.get"] as? [String: Any],
           let subtitleBody = (subtitles["message"] as? [String: Any])?["body"] as? [String: Any],
           let list = subtitleBody["subtitle_list"] as? [[String: Any]],
           let first = list.first,
           let subtitle = first["subtitle"] as? [String: Any],
           let raw = subtitle["subtitle_body"] as? String,
           let data = raw.data(using: .utf8),
           let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            let lines: [LyricLine] = entries.compactMap { entry in
                guard let text = entry["text"] as? String,
                      !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
                let time = (entry["time"] as? [String: Any])?["total"] as? Double ?? 0
                return LyricLine(time: time, text: text, isTimed: time > 0)
            }
            if !lines.isEmpty { return lines }
        }

        if let plain = lyrics?["lyrics_body"] as? String {
            let lines = LyricParser.plainLines(plain)
            if !lines.isEmpty { return lines }
        }
        return nil
    }

    private static func applyHeaders(to request: inout URLRequest) {
        request.setValue("apic-appmobile.musixmatch.com", forHTTPHeaderField: "Host")
        request.setValue("x-mxm-token-guid=", forHTTPHeaderField: "X-Cookie")
        request.setValue("10.1.1", forHTTPHeaderField: "x-mxm-app-version")
        request.setValue("Musixmatch/2025120901 CFNetwork/3860.300.31 Darwin/25.2.0", forHTTPHeaderField: "X-User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
    }
}
