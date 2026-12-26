import Foundation

// The last lyric sources ported from Trop (GPL-3.0): Netease (NetEase Cloud Music), KuGou, and
// Genius (lyrics pages read from HTML). Output is Prism's `LyricsDocument`.

// MARK: - Shared request helpers

enum TropWeb {
    static func decode<T: Decodable>(_ type: T.Type, _ request: URLRequest) async -> T? {
        guard let reply = await TropHTTP.send(request), reply.status == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: reply.data)
    }

    static func page(_ request: URLRequest) async -> String? {
        guard let reply = await TropHTTP.send(request), reply.status == 200 else { return nil }
        return String(data: reply.data, encoding: .utf8)
    }

    static let browserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36"

    /// Decodes the HTML entities that appear in lyric pages. `&amp;` goes last so it cannot re-open an entity.
    static func decodeEntities(_ text: String) -> String {
        var out = text
        let named: [(String, String)] = [
            ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&nbsp;", " "), ("&amp;", "&")
        ]
        for (entity, replacement) in named {
            out = out.replacingOccurrences(of: entity, with: replacement)
        }
        guard let regex = try? NSRegularExpression(pattern: #"&#(x?)([0-9A-Fa-f]+);"#) else { return out }
        let matches = regex.matches(in: out, range: NSRange(out.startIndex..., in: out))
        for match in matches.reversed() {
            guard let range = Range(match.range, in: out),
                  let hexRange = Range(match.range(at: 1), in: out),
                  let digitsRange = Range(match.range(at: 2), in: out),
                  let code = UInt32(out[digitsRange], radix: out[hexRange].isEmpty ? 10 : 16),
                  let scalar = Unicode.Scalar(code) else { continue }
            out.replaceSubrange(range, with: String(Character(scalar)))
        }
        return out
    }
}

// MARK: - Netease

enum TropNetease {
    private static let creditPrefixes = [
        "作词", "作曲", "编曲", "制作人", "监制", "出品", "发行", "原曲",
        "混音", "母带", "录音", "和声", "吉他", "贝斯", "键盘", "弦乐",
        "op", "sp", "lyrics", "composer", "arranger", "producer", "mixed",
        "mastered", "written"
    ]

    static func lyrics(title: String, artist: String, album: String?, duration: TimeInterval) async -> LyricsDocument? {
        let cleanTitle = TropLyricsMatching.normalize(title)
        var components = URLComponents(string: "https://music.163.com/api/search/get")
        components?.queryItems = [
            URLQueryItem(name: "s", value: "\(cleanTitle) \(artist)"),
            URLQueryItem(name: "limit", value: "10"),
            URLQueryItem(name: "type", value: "1")
        ]
        guard let url = components?.url,
              let json: [String: Any] = await searchJSON(url),
              let result = json["result"] as? [String: Any],
              let songs = result["songs"] as? [[String: Any]],
              !songs.isEmpty else { return nil }

        let expectedAlbum = TropLyricsMatching.normalize(album ?? "")
        let wantedMillis = Int(duration * 1000)
        let queryName = TropLyricsMatching.normalize(cleanTitle)
        var bestIndex = 0
        var bestScore = -Double.infinity
        for (index, song) in songs.enumerated() {
            let name = TropLyricsMatching.normalize(song["name"] as? String ?? "")
            let artists = (song["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            let albumName = TropLyricsMatching.normalize((song["album"] as? [String: Any])?["name"] as? String ?? "")
            let songMillis = song["duration"] as? Int ?? 0

            var score: Double = 0
            if name == queryName {
                score += 100
            } else if name.contains(queryName) || queryName.contains(name) {
                score += 60
            } else {
                score -= 30
            }
            if !artist.isEmpty, artists.contains(where: { TropLyricsMatching.artistMatches(artist, $0) }) {
                score += 80
            } else if !artist.isEmpty {
                score -= 20
            }
            if !expectedAlbum.isEmpty, albumName == expectedAlbum { score += 40 }
            if wantedMillis > 0, songMillis > 0 {
                score += max(0, 30 - Double(abs(songMillis - wantedMillis)) / 1000)
            }
            if score > bestScore {
                bestScore = score
                bestIndex = index
            }
        }
        guard bestScore >= 80, let songID = songs[bestIndex]["id"] else { return nil }
        return await fetchLyrics(songID: "\(songID)")
    }

    private static func fetchLyrics(songID: String) async -> LyricsDocument? {
        var components = URLComponents(string: "https://music.163.com/api/song/lyric")
        components?.queryItems = [
            URLQueryItem(name: "id", value: songID),
            URLQueryItem(name: "lv", value: "-1"),
            URLQueryItem(name: "kv", value: "-1"),
            URLQueryItem(name: "tv", value: "-1")
        ]
        guard let url = components?.url,
              let json: [String: Any] = await searchJSON(url) else { return nil }
        // The original lyric first, then the translation when there is no original.
        for key in ["lrc", "tlyric"] {
            if let block = json[key] as? [String: Any],
               let text = block["lyric"] as? String, !text.isEmpty {
                let lines = cleaned(LyricParser.parseLRC(text))
                if !lines.isEmpty { return TropHTTP.document(lines, source: .netease) }
            }
        }
        return nil
    }

    private static func searchJSON(_ url: URL) async -> [String: Any]? {
        var request = URLRequest(url: url)
        request.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        request.setValue("https://music.163.com", forHTTPHeaderField: "Origin")
        request.setValue(TropWeb.browserAgent, forHTTPHeaderField: "User-Agent")
        return await TropHTTP.json(request)
    }

    /// Drops empty lines, the "no lyrics" and "instrumental" notices, and the credit lines.
    private static func cleaned(_ lines: [LyricLine]) -> [LyricLine] {
        lines.filter { line in
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return false }
            if text.contains("暂无歌词") || text.contains("纯音乐") { return false }
            let lower = text.lowercased()
            for prefix in creditPrefixes where lower.hasPrefix(prefix) {
                let rest = lower.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
                if rest.hasPrefix(":") || rest.hasPrefix("：") { return false }
            }
            return true
        }
    }
}

// MARK: - KuGou

enum TropKugou {
    private static let durationTolerance = 8

    private struct SongList: Decodable {
        let data: Block
        struct Block: Decodable { let info: [Info] }
        struct Info: Decodable {
            let duration: Int
            let hash: String
        }
    }

    private struct CandidateList: Decodable {
        let candidates: [Candidate]
        struct Candidate: Decodable {
            let id: String
            let accesskey: String
        }
    }

    private struct Download: Decodable { let content: String }

    static func lyrics(title: String, artist: String, album: String?, duration: TimeInterval) async -> LyricsDocument? {
        let query = searchQuery(title: normalizeTitle(title), artist: normalizeArtist(artist), album: album)
        let seconds = Int(duration)
        guard let candidate = await firstCandidate(query: query, seconds: seconds),
              let raw = await download(id: candidate.id, accessKey: candidate.accesskey) else { return nil }
        return TropHTTP.document(LyricParser.parseLRC(raw), source: .kugou)
    }

    private static func firstCandidate(query: String, seconds: Int) async -> CandidateList.Candidate? {
        let songs = await searchSongs(query)
        for song in songs where seconds <= 0 || abs(song.duration - seconds) <= durationTolerance {
            if let first = await searchLyrics(hash: song.hash).first { return first }
        }
        let byKeyword = await searchLyrics(query: query, seconds: seconds)
        guard seconds <= 0 || !byKeyword.isEmpty else { return nil }
        return byKeyword.first
    }

    private static func searchSongs(_ query: String) async -> [SongList.Info] {
        var components = URLComponents(string: "https://mobileservice.kugou.com/api/v3/search/song")
        components?.queryItems = [
            URLQueryItem(name: "version", value: "9108"),
            URLQueryItem(name: "plat", value: "0"),
            URLQueryItem(name: "pagesize", value: "8"),
            URLQueryItem(name: "showtype", value: "0"),
            URLQueryItem(name: "keyword", value: query)
        ]
        guard let url = components?.url,
              let list = await TropWeb.decode(SongList.self, URLRequest(url: url)) else { return [] }
        return list.data.info
    }

    private static func searchLyrics(hash: String) async -> [CandidateList.Candidate] {
        var components = URLComponents(string: "https://lyrics.kugou.com/search")
        components?.queryItems = [
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "man", value: "yes"),
            URLQueryItem(name: "client", value: "pc"),
            URLQueryItem(name: "hash", value: hash)
        ]
        guard let url = components?.url,
              let list = await TropWeb.decode(CandidateList.self, URLRequest(url: url)) else { return [] }
        return list.candidates
    }

    private static func searchLyrics(query: String, seconds: Int) async -> [CandidateList.Candidate] {
        var components = URLComponents(string: "https://lyrics.kugou.com/search")
        var items = [
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "man", value: "yes"),
            URLQueryItem(name: "client", value: "pc"),
            URLQueryItem(name: "keyword", value: query)
        ]
        if seconds > 0 {
            items.append(URLQueryItem(name: "duration", value: String(seconds * 1000)))
        }
        components?.queryItems = items
        guard let url = components?.url,
              let list = await TropWeb.decode(CandidateList.self, URLRequest(url: url)) else { return [] }
        return list.candidates
    }

    private static func download(id: String, accessKey: String) async -> String? {
        var components = URLComponents(string: "https://lyrics.kugou.com/download")
        components?.queryItems = [
            URLQueryItem(name: "fmt", value: "lrc"),
            URLQueryItem(name: "charset", value: "utf8"),
            URLQueryItem(name: "client", value: "pc"),
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "accesskey", value: accessKey)
        ]
        guard let url = components?.url,
              let reply = await TropWeb.decode(Download.self, URLRequest(url: url)),
              let data = Data(base64Encoded: reply.content),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }

    private static func searchQuery(title: String, artist: String, album: String?) -> String {
        var query = title + " - " + artist
        if let album, !album.isEmpty {
            query += " " + album
        }
        return query
    }

    private static func normalizeTitle(_ title: String) -> String {
        title
            .replacingOccurrences(of: #"\(.*\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"（.*）"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"「.*」"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"『.*』"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"<.*>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"《.*》"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"〈.*〉"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"＜.*＞"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeArtist(_ artist: String) -> String {
        artist
            .replacingOccurrences(of: ", ", with: "、")
            .replacingOccurrences(of: " & ", with: "、")
            .replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: "和", with: "、")
            .replacingOccurrences(of: #"\(.*\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"（.*）"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Genius

enum TropGenius {
    private struct Search: Decodable {
        let response: Response
        struct Response: Decodable { let sections: [Section] }
        struct Section: Decodable { let hits: [Hit]? }
        struct Hit: Decodable { let result: Result }
        struct Result: Decodable { let url: String }
    }

    static func lyrics(title: String, artist: String) async -> LyricsDocument? {
        for variant in titleVariants(title) {
            if let document = await fetchOnce(artist: artist, title: variant) { return document }
        }
        return nil
    }

    private static func fetchOnce(artist: String, title: String) async -> LyricsDocument? {
        var components = URLComponents(string: "https://genius.com/api/search/song")
        components?.queryItems = [
            URLQueryItem(name: "per_page", value: "20"),
            URLQueryItem(name: "q", value: "\(artist) \(title)")
        ]
        guard let url = components?.url,
              let search = await TropWeb.decode(Search.self, htmlRequest(url)) else { return nil }
        let hits = search.response.sections.compactMap { $0.hits }.flatMap { $0 }
        guard let first = hits.first, let pageURL = URL(string: first.result.url),
              let html = await TropWeb.page(htmlRequest(pageURL)) else { return nil }
        let containers = containers(in: html)
        guard !containers.isEmpty else { return nil }
        let combined = containers.map(strippingExcluded).joined(separator: "<br>")
        return TropHTTP.document(LyricParser.plainLines(htmlToText(combined)), source: .genius)
    }

    private static func htmlRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(TropWeb.browserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        return request
    }

    private static func titleVariants(_ title: String) -> [String] {
        var variants: [String] = []
        func add(_ value: String) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !variants.contains(trimmed) { variants.append(trimmed) }
        }
        add(title)
        add(
            title
                .replacingOccurrences(of: #"\([^)]*\)"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\[[^\]]*\]"#, with: "", options: .regularExpression)
        )
        add(title.replacingOccurrences(of: #"(?i)\s*(feat\.?|ft\.?|featuring).*$"#, with: "", options: .regularExpression))
        return variants
    }

    /// The inner HTML of every `data-lyrics-container` block.
    private static func containers(in html: String) -> [String] {
        var results: [String] = []
        let marker = "data-lyrics-container=\"true\""
        var scan = html.startIndex
        while let markerRange = html.range(of: marker, range: scan..<html.endIndex) {
            guard let tagClose = html[markerRange.upperBound...].firstIndex(of: ">") else { break }
            let innerStart = html.index(after: tagClose)
            var pos = innerStart
            var depth = 1
            var innerEnd: String.Index?
            while pos < html.endIndex {
                let rest = html[pos...]
                if rest.hasPrefix("<div") {
                    depth += 1
                    pos = html.index(pos, offsetBy: 4)
                } else if rest.hasPrefix("</div>") {
                    depth -= 1
                    if depth == 0 { innerEnd = pos }
                    pos = html.index(pos, offsetBy: 6)
                    if depth == 0 { break }
                } else {
                    pos = html.index(after: pos)
                }
            }
            guard let end = innerEnd else { break }
            results.append(String(html[innerStart..<end]))
            scan = pos
        }
        return results
    }

    /// Removes blocks Genius marks as not part of the lyrics (annotations, contributor notes).
    private static func strippingExcluded(_ html: String) -> String {
        var output = html
        let marker = "data-exclude-from-selection=\"true\""
        while let markerRange = output.range(of: marker) {
            guard let tagStart = output[..<markerRange.lowerBound].lastIndex(of: "<"),
                  let tagEnd = output[tagStart...].firstIndex(of: ">") else { break }
            var pos = output.index(after: tagEnd)
            var depth = 1
            var end: String.Index?
            while pos < output.endIndex {
                let rest = output[pos...]
                if rest.hasPrefix("<div") {
                    depth += 1
                    pos = output.index(pos, offsetBy: 4)
                } else if rest.hasPrefix("</div>") {
                    depth -= 1
                    pos = output.index(pos, offsetBy: 6)
                    if depth == 0 {
                        end = pos
                        break
                    }
                } else {
                    pos = output.index(after: pos)
                }
            }
            guard let closing = end else { break }
            output.removeSubrange(tagStart..<closing)
        }
        return output
    }

    private static func htmlToText(_ html: String) -> String {
        let breaks = html
            .replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "</p>", with: "\n")
        let stripped = breaks.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        return TropWeb.decodeEntities(stripped)
    }
}
