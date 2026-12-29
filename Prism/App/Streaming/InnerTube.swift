import Foundation

/// A track YouTube Music knows about but we do not have on disk.
struct RemoteTrack: Identifiable, Hashable {
    let id: String          // videoId
    let title: String
    let artist: String
    let album: String
    let duration: TimeInterval
    let artworkURL: URL?
    /// The album this song's row links to, as YouTube Music gives it (`MPREb…`). Opening the
    /// album from the link is what finds the right record: a search by name can return another
    /// release by the same artist, which is how a single opened a different single.
    var albumID: String? = nil
    /// The artist's channel page (`UC…`) for the first artist on the row. Opening an artist from the
    /// player goes straight to this page, as Metrolist does, instead of searching for the name.
    var artistID: String? = nil
    /// Every artist link on the row, by name: the main artist and the featured ones, each to its channel.
    var artistLinks: [String: String] = [:]
    /// YouTube Music marks explicit songs with a badge on the row. The listener sees it; the
    /// matcher never reads it.
    var isExplicit: Bool = false
    /// A user-uploaded video rather than a catalogue song. Its artist is the uploader and it has no album.
    var isVideo: Bool = false
}

/// What a catalogue search row is. Songs play; the rest open a page. Before this existed
/// every row was assumed to be a song, which is why the Albums and Artists scopes could not
/// work even as filters — there was nothing to hold an album in.
enum RemoteKind: String, Hashable {
    case song, album, artist, playlist, video, unknown
}

/// One row of a catalogue search.
struct RemoteSearchItem: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let artworkURL: URL?
    let kind: RemoteKind
    /// Set for songs: the whole row, artist and duration included, ready for the player.
    let track: RemoteTrack?
    /// Set for everything that opens a page.
    let browseID: String?

    var isPlayable: Bool { track != nil }
}

/// The smallest useful InnerTube client: anonymous WEB_REMIX, search only.
///
/// No credentials, no account, no sign-in — which is also why it cannot touch
/// the user's library yet. Everything here is `async` and Foundation-only, so
/// it compiles at the iOS 15 floor and can be unit-tested without a network.
/// The visitor id YouTube issues on first contact.
///
/// Every browse response carries one in `responseContext`. Sending it back with
/// later requests — especially `player` — is what keeps the session looking like
/// one machine instead of a new stranger per request.
enum VisitorData {
    private static let lock = NSLock()
    private static var stored: String?

    static var current: String? {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    /// Pulled out of any answer that carries it, quietly.
    static func remember(from json: [String: Any]) {
        guard let context = json["responseContext"] as? [String: Any],
              let value = context["visitorData"] as? String,
              !value.isEmpty
        else { return }
        lock.lock()
        let changed = stored != value
        stored = value
        lock.unlock()
        if changed { Trace.mark("visitor captured") }
    }
}

enum InnerTube {
    /// The public web key that the music.youtube.com bundle ships. Not a
    /// secret: it is embedded in the site. It can and does get rotated, which
    /// is why it lives in one place.
    static let apiKey = "AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8"

    /// WEB_REMIX is the YouTube Music web client. The version string is
    /// cosmetic; the API does not validate it tightly.
    static let clientVersion = "1.20261213.16.00"

    /// `params` for "songs only" in a search — base64 protobuf. Songs come back
    /// without the video noise that makes a music search feel wrong.
    static let songsFilter = "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D"

    /// `params` per scope: the same base64 protobufs the web client sends. An empty
    /// `params` is the unfiltered answer, which is what "All" is.
    static let albumFilter = "EgWKAQIYAWoKEAkQChAFEAMQBA%3D%3D"
    static let artistFilter = "EgWKAQIgAWoKEAkQBBANEAUQBA%3D%3D"
    /// YouTube Music's "Videos" search filter (the value ytmusicapi uses). Without it, a search for
    /// videos ran unfiltered and kept only the few videos the mixed answer happened to contain.
    static let videosFilter = "EgWKAQIQAWoKEAkQBRAKEAMQBA%3D%3D"

    /// Songs only. Kept as its own entry point because it is the one call the playback
    /// path uses.
    static func search(_ query: String, limit: Int = 30) async throws -> [RemoteTrack] {
        let json = try await searchJSON(query, filter: songsFilter)
        return Array(parseTrackRenders(in: json).prefix(limit))
    }

    /// A search as rows of mixed kinds: songs that play, albums and artists that open a
    /// page. The scopes in the Search screen are this, with a filter.
    static func searchItems(
        _ query: String,
        filter: String?,
        limit: Int = 40
    ) async throws -> [RemoteSearchItem] {
        let json = try await searchJSON(query, filter: filter)
        return parseSearchItems(in: json, limit: limit)
    }

    private static func searchJSON(_ query: String, filter: String?) async throws -> [String: Any] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [:] }

        var request = URLRequest(url: URL(string: "https://music.youtube.com/youtubei/v1/search?key=\(apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.timeoutInterval = 15
        for (field, value) in await YouTubeAuth.headers() {
            request.setValue(value, forHTTPHeaderField: field)
        }

        var body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB_REMIX",
                    "clientVersion": clientVersion,
                    "hl": "en",
                    "gl": "US",
                ],
            ],
            "query": trimmed,
        ]
        if let filter { body["params"] = filter }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw InnerTubeError.http((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InnerTubeError.malformed
        }
        return json
    }

    // MARK: - Search rows

    /// Both shapes in the order they appear: `musicTwoRowItemRenderer` for albums, artists
    /// and playlists, `musicResponsiveListItemRenderer` for songs. De-duplicated by id,
    /// because the same album can appear in a shelf and in the top result card.
    static func parseSearchItems(in json: [String: Any], limit: Int = 40) -> [RemoteSearchItem] {
        var found: [RemoteSearchItem] = []
        collectSearchItems(in: json, into: &found)

        var seen = Set<String>()
        var unique: [RemoteSearchItem] = []
        for item in found where seen.insert(item.id).inserted {
            unique.append(item)
            if unique.count >= limit { break }
        }
        return unique
    }

    private static func collectSearchItems(in node: Any, into found: inout [RemoteSearchItem]) {
        if let dictionary = node as? [String: Any] {
            if let render = dictionary["musicResponsiveListItemRenderer"] as? [String: Any] {
                if let item = searchItem(fromList: render) { found.append(item) }
            } else if let render = dictionary["musicTwoRowItemRenderer"] as? [String: Any] {
                if let item = searchItem(fromCard: render) { found.append(item) }
            }
            for value in dictionary.values { collectSearchItems(in: value, into: &found) }
        } else if let array = node as? [Any] {
            for value in array { collectSearchItems(in: value, into: &found) }
        }
    }

    /// A list row is either a song (a video id) or a catalogue row with no video at all —
    /// which is what the Albums and Artists tabs return. Treating every list row as a song is
    /// why those two tabs were empty: the rows were there, and every one of them was thrown
    /// away for having no video id.
    private static func searchItem(fromList render: [String: Any]) -> RemoteSearchItem? {
        if let track = track(from: render) {
            return RemoteSearchItem(
                id: track.id,
                title: track.title,
                subtitle: [track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · "),
                artworkURL: track.artworkURL,
                kind: .song,
                track: track,
                browseID: nil
            )
        }

        let columns = flexColumns(in: render)
        guard let titleRuns = columns.first else { return nil }
        let title = titleRuns.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let details = columns.count > 1 ? columns[1].map(\.text) : []
        let subtitle = details
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "•" && $0 != "·" }
            .joined(separator: " · ")

        let found = endpoints(in: render)
        guard let browseID = found.browseID else { return nil }
        return RemoteSearchItem(
            id: browseID,
            title: title,
            subtitle: subtitle,
            artworkURL: largestThumbnail(in: render),
            kind: kind(pageType: found.pageType, browseID: browseID, videoID: nil),
            track: nil,
            browseID: browseID
        )
    }

    /// Which page a row opens, in the order the answer states it.
    ///
    /// The row's own `navigationEndpoint` first, then the play button's, and only then a walk
    /// of everything else with the text runs taken out. A search row carries a **second** set
    /// of links inside its subtitle — the artist of an album, the owner of a playlist — and the
    /// old walk took whichever endpoint it met first. `Dictionary` order in Swift is not stable,
    /// so which one won changed between launches: an album opened the artist's page with the
    /// artist's photograph, and a playlist opened its owner's channel, on some runs and not
    /// others. The row's own endpoint is the only one that says what the row *is*.
    static func endpoints(in render: [String: Any]) -> (videoID: String?, browseID: String?, pageType: String) {
        if let navigation = render["navigationEndpoint"] as? [String: Any] {
            let found = walkEndpoints(in: navigation)
            if found.videoID != nil || found.browseID != nil { return found }
        }
        // A song's row keeps its link on the play button, under `overlay`.
        if let overlay = render["overlay"] as? [String: Any] {
            let found = walkEndpoints(in: overlay)
            if found.videoID != nil || found.browseID != nil { return found }
        }
        // Everything else, minus the text: a run in a subtitle is a link to somebody else.
        var structural = render
        for key in ["flexColumns", "title", "subtitle", "longBylineText", "shortBylineText", "description"] {
            structural.removeValue(forKey: key)
        }
        return walkEndpoints(in: structural)
    }

    static func walkEndpoints(in node: Any) -> (videoID: String?, browseID: String?, pageType: String) {
        var videoID: String?
        var browseID: String?
        var pageType = ""
        visitEndpoints(node) { endpoint in
            if videoID == nil, let id = endpoint["videoId"] as? String, !id.isEmpty { videoID = id }
            if browseID == nil, let id = endpoint["browseId"] as? String, !id.isEmpty { browseID = id }
            if pageType.isEmpty,
               let configs = endpoint["browseEndpointContextSupportedConfigs"] as? [String: Any],
               let music = configs["browseEndpointContextMusicConfig"] as? [String: Any],
               let type = music["pageType"] as? String {
                pageType = type
            }
        }
        return (videoID, browseID, pageType)
    }

    private static func searchItem(fromCard render: [String: Any]) -> RemoteSearchItem? {
        guard let title = text(of: render["title"]), !title.isEmpty else { return nil }

        var subtitle = ""
        if let runs = (render["subtitle"] as? [String: Any])?["runs"] as? [[String: Any]] {
            subtitle = runs
                .compactMap { $0["text"] as? String }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0 != "•" && $0 != "·" }
                .joined(separator: " · ")
        }

        let found = endpoints(in: render)
        if found.pageType.contains("PODCAST") || found.pageType.contains("EPISODE") { return nil }
        guard let id = found.browseID ?? found.videoID else { return nil }

        return RemoteSearchItem(
            id: id,
            title: title,
            subtitle: subtitle,
            artworkURL: largestThumbnail(in: render),
            kind: kind(pageType: found.pageType, browseID: found.browseID, videoID: found.videoID),
            track: nil,
            browseID: found.browseID
        )
    }

    /// The page type YouTube Music states, and the id as the second opinion. Albums are
    /// `MPRE…`, channels `UC…`, playlists `VL…` — the same prefixes the router uses.
    private static func kind(pageType: String, browseID: String?, videoID: String?) -> RemoteKind {
        // Podcasts and their episodes have the same row shape as a record and no business
        // in a music list.
        if pageType.contains("PODCAST") || pageType.contains("EPISODE") { return .unknown }
        if pageType.contains("ALBUM") { return .album }
        if pageType.contains("ARTIST") { return .artist }
        if pageType.contains("PLAYLIST") { return .playlist }
        if pageType.contains("SONG") || pageType.contains("VIDEO") { return .song }
        guard let browseID else { return videoID == nil ? .unknown : .song }
        if browseID.hasPrefix("UC") { return .artist }
        if browseID.hasPrefix("MPRE") { return .album }
        if browseID.hasPrefix("VL") { return .playlist }
        return .unknown
    }

    private static func visitEndpoints(_ node: Any, visit: ([String: Any]) -> Void) {
        if let dictionary = node as? [String: Any] {
            if let watch = dictionary["watchEndpoint"] as? [String: Any] { visit(watch) }
            if let browse = dictionary["browseEndpoint"] as? [String: Any] { visit(browse) }
            for value in dictionary.values { visitEndpoints(value, visit: visit) }
        } else if let array = node as? [Any] {
            for value in array { visitEndpoints(value, visit: visit) }
        }
    }

    // MARK: - Parsing (pure, and tested)

    /// Walks the response for `musicResponsiveListItemRenderer` nodes. InnerTube
    /// nests these differently by endpoint and by day, so a recursive search is
    /// more durable than a fixed path.
    static func parseTrackRenders(in json: [String: Any]) -> [RemoteTrack] {
        var found: [RemoteTrack] = []
        collectRenders(in: json, into: &found)
        return found
    }

    private static func collectRenders(in node: Any, into found: inout [RemoteTrack]) {
        if let dictionary = node as? [String: Any] {
            if let render = dictionary["musicResponsiveListItemRenderer"] as? [String: Any],
               let track = track(from: render) {
                found.append(track)
            }
            for value in dictionary.values {
                collectRenders(in: value, into: &found)
            }
        } else if let array = node as? [Any] {
            for value in array {
                collectRenders(in: value, into: &found)
            }
        }
    }

    static func track(from render: [String: Any]) -> RemoteTrack? {
        // Episodes wear a song's clothes: same renderer, a duration, an artist line. The
        // renderer says what it is, and the first detail run says "Episode".
        if let type = render["musicItemType"] as? String,
           type.contains("PODCAST") || type.contains("EPISODE") {
            return nil
        }
        if let first = flexColumns(in: render).dropFirst().first?.first?.text
            .trimmingCharacters(in: .whitespacesAndNewlines),
           skippedKinds.contains(first) {
            return nil
        }
        guard let id = videoID(in: render) else { return nil }

        let columns = flexColumns(in: render)
        guard let titleRun = columns.first, !titleRun.isEmpty else { return nil }
        let title = titleRun.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        // Second column: "Song · Artist · Album · 3:45" as separate runs, with
        // the separators as their own runs. Kind labels are dropped.
        let details = columns.count > 1 ? columns[1] : []
        var duration: TimeInterval = 0
        var linkedArtists: [String] = []
        var fields: [String] = []
        // Joiners between names: "A & B", "A, B", "A feat. B". They are not names and not albums.
        let joiners: Set<String> = ["•", "·", ",", "&", "and", "x", "feat.", "feat", "ft.", "with"]
        for (index, run) in details.enumerated() {
            let trimmed = run.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || joiners.contains(trimmed.lowercased()) { continue }
            if run.isArtist {
                linkedArtists.append(trimmed)
                continue
            }
            if index == 0 && kindLabels.contains(trimmed) { continue }
            if let seconds = seconds(from: trimmed) {
                duration = seconds
                continue
            }
            // "396 M reproducciones", "940K views", "13 M plays": a single has no album, so the
            // row puts its play count where the album would be. Keeping it made the album
            // "396 M reproducciones", which then went into the JioSaavn query — and a query no
            // catalogue can answer is a song that will not play.
            if isCount(trimmed) { continue }
            fields.append(trimmed)
        }
        // Rows that carry their length in a fixed column rather than the details line (album
        // pages do this) still have one.
        if duration == 0, let fixed = render["fixedColumns"] as? [Any] {
            for column in fixed {
                guard let dict = column as? [String: Any],
                      let inner = dict["musicResponsiveListItemFixedColumnRenderer"] as? [String: Any],
                      let text = text(of: inner["text"]),
                      let seconds = seconds(from: text)
                else { continue }
                duration = seconds
                break
            }
        }

        // With linked artists, the artist is every one of them, and the album is the first
        // plain text. Without links, the old reading holds: the first text is the artist.
        let artist: String
        let album: String
        if !linkedArtists.isEmpty {
            var seen = Set<String>()
            artist = linkedArtists.filter { seen.insert($0).inserted }.joined(separator: ", ")
            album = fields.first ?? ""
        } else {
            artist = fields.first ?? ""
            album = fields.count > 1 ? fields[1] : ""
        }

        return RemoteTrack(
            id: id,
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            artworkURL: largestThumbnail(in: render),
            albumID: albumBrowseID(in: render),
            artistID: artistBrowseID(in: render),
            artistLinks: artistLinks(in: render),
            isExplicit: hasExplicitBadge(render)
        )
    }

    /// The explicit badge on a row: an inline badge whose icon is YouTube Music's explicit mark.
    private static func hasExplicitBadge(_ render: [String: Any]) -> Bool {
        guard let badges = render["badges"] as? [Any] else { return false }
        for badge in badges {
            guard let dict = badge as? [String: Any],
                  let inner = dict["musicInlineBadgeRenderer"] as? [String: Any],
                  let icon = inner["icon"] as? [String: Any],
                  (icon["iconType"] as? String) == "MUSIC_EXPLICIT_BADGE"
            else { continue }
            return true
        }
        return false
    }

    /// The album a song row links to: the browse ID on the link in its details line. Only a
    /// release's own page (`MPRE…`) counts, so an artist or a playlist link is never taken for one.
    /// Every channel link on the row's details line, by the name the link shows.
    private static func artistLinks(in render: [String: Any]) -> [String: String] {
        guard let raw = render["flexColumns"] as? [Any], raw.count > 1,
              let column = raw[1] as? [String: Any],
              let flex = column["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
              let text = flex["text"] as? [String: Any],
              let runs = text["runs"] as? [[String: Any]]
        else { return [:] }
        var links: [String: String] = [:]
        for run in runs {
            guard let endpoint = run["navigationEndpoint"] as? [String: Any],
                  let browse = endpoint["browseEndpoint"] as? [String: Any],
                  let id = browse["browseId"] as? String,
                  id.hasPrefix("UC"),
                  let name = run["text"] as? String, !name.isEmpty
            else { continue }
            links[name] = links[name] ?? id
        }
        return links
    }

    /// The first artist link on the row's details line: the channel id of the first artist.
    private static func artistBrowseID(in render: [String: Any]) -> String? {
        guard let raw = render["flexColumns"] as? [Any], raw.count > 1,
              let column = raw[1] as? [String: Any],
              let flex = column["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
              let text = flex["text"] as? [String: Any],
              let runs = text["runs"] as? [[String: Any]]
        else { return nil }
        for run in runs {
            guard let endpoint = run["navigationEndpoint"] as? [String: Any],
                  let browse = endpoint["browseEndpoint"] as? [String: Any],
                  let id = browse["browseId"] as? String,
                  id.hasPrefix("UC")
            else { continue }
            return id
        }
        return nil
    }

    private static func albumBrowseID(in render: [String: Any]) -> String? {
        guard let raw = render["flexColumns"] as? [Any], raw.count > 1,
              let column = raw[1] as? [String: Any],
              let flex = column["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
              let text = flex["text"] as? [String: Any],
              let runs = text["runs"] as? [[String: Any]]
        else { return nil }
        for run in runs {
            guard let endpoint = run["navigationEndpoint"] as? [String: Any],
                  let browse = endpoint["browseEndpoint"] as? [String: Any],
                  let id = browse["browseId"] as? String,
                  id.hasPrefix("MPRE")
            else { continue }
            return id
        }
        // Not in the details line: a single's album can sit in another column, or only in the
        // row's menu. The same rule as for the details, applied to the whole row.
        return firstAlbumLink(in: render)
    }

    /// The first link to an album page anywhere in a node.
    private static func firstAlbumLink(in node: Any) -> String? {
        if let dict = node as? [String: Any] {
            if let endpoint = dict["browseEndpoint"] as? [String: Any],
               let id = endpoint["browseId"] as? String,
               id.hasPrefix("MPRE") {
                return id
            }
            for value in dict.values {
                if let found = firstAlbumLink(in: value) { return found }
            }
        } else if let array = node as? [Any] {
            for value in array {
                if let found = firstAlbumLink(in: value) { return found }
            }
        }
        return nil
    }

    /// The album a song belongs to, asked of YouTube Music for that one song. Used when the row the
    /// song came from did not carry the album's link.
    static func albumID(forVideo videoID: String) async -> String? {
        guard !videoID.isEmpty else { return nil }
        var request = URLRequest(url: URL(string: "https://music.youtube.com/youtubei/v1/next?key=\(apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.timeoutInterval = 15
        for (field, value) in await YouTubeAuth.headers() {
            request.setValue(value, forHTTPHeaderField: field)
        }
        let body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB_REMIX",
                    "clientVersion": clientVersion,
                    "hl": "en",
                    "gl": "US",
                ],
            ],
            "videoId": videoID,
            "isAudioOnly": true,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        request.httpBody = data
        guard let (answer, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: answer) as? [String: Any]
        else { return nil }
        return albumLink(forVideo: videoID, in: json)
    }

    /// The album link on this song's own entry in the answer, and on no other shelf of it.
    private static func albumLink(forVideo videoID: String, in node: Any) -> String? {
        if let dict = node as? [String: Any] {
            if let panel = dict["playlistPanelVideoRenderer"] as? [String: Any],
               (panel["videoId"] as? String) == videoID,
               let id = firstAlbumLink(in: panel) {
                return id
            }
            for value in dict.values {
                if let found = albumLink(forVideo: videoID, in: value) { return found }
            }
        } else if let array = node as? [Any] {
            for value in array {
                if let found = albumLink(forVideo: videoID, in: value) { return found }
            }
        }
        return nil
    }


    // MARK: - Up next (YouTube Music's own queue)

    /// The radio queue YouTube Music would play after this track.
    ///
    /// This is the half BitChord borrows: the audio comes from a scraper, but the
    /// **order** is not invented — it is the service's own "up next", so what
    /// follows is the track the listener would have got there, not a similar
    /// title picked by us.
    static func nextUp(videoID: String, limit: Int = 25) async throws -> [RemoteTrack] {
        try await nextUpResponse(videoID: videoID, limit: limit).tracks
    }

    /// The radio's up-next tracks, and the whole answer. The answer carries the account's like
    /// state for each row (`likeButtonRenderer`), which the caller reads, so the queue shows what
    /// the account says rather than what this phone last remembered.
    static func nextUpResponse(videoID: String, limit: Int = 25) async throws -> (tracks: [RemoteTrack], json: [String: Any]) {
        guard !videoID.isEmpty else { return ([], [:]) }

        var request = URLRequest(url: URL(string: "https://music.youtube.com/youtubei/v1/next?key=\(apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.timeoutInterval = 15
        for (field, value) in await YouTubeAuth.headers() {
            request.setValue(value, forHTTPHeaderField: field)
        }

        let body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB_REMIX",
                    "clientVersion": clientVersion,
                    "hl": "en",
                    "gl": "US",
                ],
            ],
            "videoId": videoID,
            // The radio the web client builds for a single song. Without a
            // playlist id the answer is the watch-next panel only, which carries
            // far fewer entries.
            "playlistId": "RDAMVM" + videoID,
            "isAudioOnly": true,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw InnerTubeError.http((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InnerTubeError.malformed
        }
        let items = parsePanelRenders(in: json).filter { $0.id != videoID }
        return (Array(items.prefix(limit)), json)
    }

    /// The next part of a radio, from the token its last answer named. The same request as the first
    /// part, with the token in place of the song.
    static func radioPage(continuation: String, limit: Int = 20) async throws -> (tracks: [RemoteTrack], json: [String: Any]) {
        var request = URLRequest(url: URL(string: "https://music.youtube.com/youtubei/v1/next?key=\(apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.timeoutInterval = 15
        for (field, value) in await YouTubeAuth.headers() {
            request.setValue(value, forHTTPHeaderField: field)
        }
        let body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB_REMIX",
                    "clientVersion": clientVersion,
                    "hl": "en",
                    "gl": "US",
                ],
            ],
            "continuation": continuation,
            "isAudioOnly": true,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw InnerTubeError.http((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InnerTubeError.malformed
        }
        return (Array(parsePanelRenders(in: json).prefix(limit)), json)
    }

    /// The token for the radio's next part, read from the radio panel of an answer only. The panel is
    /// the one list in the answer that is the queue, so a token from another tab cannot be taken.
    static func radioContinuation(in json: [String: Any]) -> String? {
        guard let panel = radioPanel(in: json),
              let continuations = panel["continuations"] as? [[String: Any]] else { return nil }
        for entry in continuations {
            for key in ["nextRadioContinuationData", "nextContinuationData"] {
                if let data = entry[key] as? [String: Any], let token = data["continuation"] as? String {
                    return token
                }
            }
        }
        return nil
    }

    private static func radioPanel(in node: Any) -> [String: Any]? {
        if let dictionary = node as? [String: Any] {
            for key in ["playlistPanelRenderer", "playlistPanelContinuation"] {
                if let panel = dictionary[key] as? [String: Any] { return panel }
            }
            for value in dictionary.values {
                if let panel = radioPanel(in: value) { return panel }
            }
        } else if let array = node as? [Any] {
            for value in array {
                if let panel = radioPanel(in: value) { return panel }
            }
        }
        return nil
    }

    /// Walks for `playlistPanelVideoRenderer`, for the same reason the search
    /// parser walks: the path to it differs between answers and changes without
    /// notice. A wrapper renderer holds the primary one, which the walk reaches.
    static func parsePanelRenders(in json: [String: Any]) -> [RemoteTrack] {
        var found: [RemoteTrack] = []
        var seen = Set<String>()
        func walk(_ node: Any) {
            if let dictionary = node as? [String: Any] {
                if let render = dictionary["playlistPanelVideoRenderer"] as? [String: Any],
                   let track = panelTrack(from: render),
                   !seen.contains(track.id) {
                    seen.insert(track.id)
                    found.append(track)
                }
                for value in dictionary.values { walk(value) }
            } else if let array = node as? [Any] {
                for value in array { walk(value) }
            }
        }
        walk(json)
        return found
    }

    static func panelTrack(from render: [String: Any]) -> RemoteTrack? {
        guard let id = render["videoId"] as? String, !id.isEmpty else { return nil }
        guard let title = text(of: render["title"]), !title.isEmpty else { return nil }

        // Byline runs read "Artist • Topic" or "Artist • Album" with the
        // separators as their own runs; the first name is the one worth keeping.
        let byline = text(of: render["longBylineText"]) ?? ""
        let segments = byline
            .split(separator: "•")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let artist = segments.first ?? ""
        // A song's byline is "Artist • Album • Year" in the queue; a video's is "Channel • 1.2M views".
        // The second segment is the album only when it is not one of those other things.
        let album = segments.dropFirst().first(where: isAlbumSegment) ?? ""
        let duration = text(of: render["lengthText"]).flatMap { seconds(from: $0) } ?? 0

        return RemoteTrack(
            id: id,
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            artworkURL: largestThumbnail(in: render)
        )
    }

    /// Whether a byline segment names an album: not empty, not a year, not a view count, and not one of
    /// the words YouTube puts in bylines in place of an album.
    static func isAlbumSegment(_ segment: String) -> Bool {
        let lower = segment.lowercased()
        if segment.isEmpty || segment.count < 2 { return false }
        if Int(segment) != nil { return false }                       // a year
        if lower.contains("view") || lower.contains("subscriber") { return false }
        return !["topic", "song", "video", "single", "ep", "album"].contains(lower)
    }

    /// A text node is either `{simpleText}` or `{runs:[{text}]}`, and which one
    /// it is has changed between answers.
    private static func text(of node: Any?) -> String? {
        guard let dictionary = node as? [String: Any] else { return nil }
        if let simple = dictionary["simpleText"] as? String, !simple.isEmpty { return simple }
        if let runs = dictionary["runs"] as? [[String: Any]] {
            let joined = runs.compactMap { $0["text"] as? String }.joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    private static let kindLabels: Set<String> = ["Song", "Video", "Album", "Playlist", "Single", "EP", "Artist"]

    /// Words a play or view count ends with, in the languages this app has seen answers in.
    private static let countWords = [
        "play", "plays", "view", "views", "watch", "listener", "listeners",
        "reproducción", "reproducciones", "visualización", "visualizaciones",
        "vista", "vistas", "abonnés", "aufrufe", "visualizzazioni", "reproduções",
    ]

    /// True for "396 M reproducciones" and false for "KMT": a number, then one of the words
    /// above. Deliberately narrow — an album called "Views" is a real album.
    static func isCount(_ text: String) -> Bool {
        let lower = text.lowercased()
        guard lower.rangeOfCharacter(from: .decimalDigits) != nil else { return false }
        return countWords.contains { lower.contains($0) }
    }

    /// Kinds a music list must not contain at all. `kindLabels` are dropped from the text of
    /// a row that is still a song; these rows are not songs.
    private static let skippedKinds: Set<String> = ["Episode", "Episodes", "Podcast", "Podcasts"]

    private static func flexColumns(in render: [String: Any]) -> [[Run]] {
        guard let raw = render["flexColumns"] as? [Any] else { return [] }
        return raw.compactMap { column in
            guard let dict = column as? [String: Any],
                  let flex = dict["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
                  let text = flex["text"] as? [String: Any],
                  let runs = text["runs"] as? [[String: Any]]
            else { return nil }
            return runs.map { run -> Run in
                // A run that links to a channel is an artist. Keeping that link is what lets a
                // row with two artists, or a featured one, show all of them.
                let endpoint = (run["navigationEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any]
                let browse = endpoint?["browseId"] as? String
                let config = endpoint?["browseEndpointContextSupportedConfigs"] as? [String: Any]
                let pageType = (config?["browseEndpointContextMusicConfig"] as? [String: Any])?["pageType"] as? String
                let isArtist = pageType == "MUSICARTIST" || (browse?.hasPrefix("UC") ?? false)
                return Run(text: run["text"] as? String ?? "", browseID: browse, isArtist: isArtist)
            }
        }
    }

    struct Run {
        let text: String
        var browseID: String? = nil
        var isArtist: Bool = false
    }

    /// The song's video id, read in the order Metrolist reads it: the row's playlist data first,
    /// then its own link, then the play button on its art, then the link on its title. The first
    /// one that is there wins, so the answer does not depend on the order of the keys in the JSON.
    private static func videoID(in render: [String: Any]) -> String? {
        if let item = render["playlistItemData"] as? [String: Any],
           let id = item["videoId"] as? String,
           !id.isEmpty {
            return id
        }
        if let navigation = render["navigationEndpoint"], let id = watchVideoID(navigation) {
            return id
        }
        if let overlay = render["overlay"] as? [String: Any],
           let thumb = overlay["musicItemThumbnailOverlayRenderer"] as? [String: Any],
           let content = thumb["content"] as? [String: Any],
           let button = content["musicPlayButtonRenderer"] as? [String: Any],
           let play = button["playNavigationEndpoint"],
           let id = watchVideoID(play) {
            return id
        }
        if let columns = render["flexColumns"] as? [Any],
           let column = columns.first as? [String: Any],
           let flex = column["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
           let text = flex["text"] as? [String: Any],
           let runs = text["runs"] as? [[String: Any]] {
            for run in runs {
                if let navigation = run["navigationEndpoint"], let id = watchVideoID(navigation) {
                    return id
                }
            }
        }
        return nil
    }

    /// The `watchEndpoint` video id of a navigation node, looking through the wrappers YouTube Music
    /// puts around it (the same wrappers Metrolist looks through).
    private static func watchVideoID(_ node: Any) -> String? {
        guard let dictionary = node as? [String: Any] else { return nil }
        if let watch = dictionary["watchEndpoint"] as? [String: Any],
           let id = watch["videoId"] as? String,
           !id.isEmpty {
            return id
        }
        for key in ["innertubeCommand", "playNavigationEndpoint", "navigationEndpoint", "command"] {
            if let inner = dictionary[key], let id = watchVideoID(inner) {
                return id
            }
        }
        return nil
    }

    /// "3:45" or "1:02:44" → seconds. Anything else is not a duration.
    static func seconds(from text: String) -> TimeInterval? {
        let parts = text.split(separator: ":")
        guard (2...3).contains(parts.count) else { return nil }
        var total: TimeInterval = 0
        for part in parts {
            guard let value = Int(part), value >= 0 else { return nil }
            total = total * 60 + TimeInterval(value)
        }
        return total > 0 ? total : nil
    }

    /// Google's image service encodes the size in the URL (`=w60-h60-l90`). Asking for
    /// the size the server happened to send is why covers looked soft; rewriting the
    /// suffix asks for the size the screen actually needs.
    static func upgradedThumbnail(_ url: String) -> String {
        guard url.contains("googleusercontent") || url.contains("ggpht") else { return url }
        if let range = url.range(of: "=w[0-9]+-h[0-9]+.*", options: .regularExpression) {
            return url.replacingCharacters(in: range, with: "=w1200-h1200-l99-k-nd")
        }
        // `=sN` sizes (with flags such as `-c-k`) are the same kind of URL. Only the number changes
        // and the flags the URL already carries stay, so nothing it asked for is dropped. `=s0`
        // already means the original, and a size at or above 1200 is left as it is.
        if let range = url.range(of: "=s[0-9]+", options: .regularExpression),
           let size = Int(url[range].dropFirst(2)),
           size > 0, size < 1200 {
            return url.replacingCharacters(in: range, with: "=s1200")
        }
        return url
    }

    /// The row's largest picture.
    ///
    /// Its own `thumbnail` first: a row can carry a second picture inside its text runs (an
    /// artist's avatar beside a name), and "largest in the whole node" is how an album card
    /// ended up wearing the artist's face.
    static func largestThumbnail(in render: [String: Any]) -> URL? {
        if let thumbnail = render["thumbnail"] as? [String: Any],
           let found = largestImage(in: thumbnail) {
            return found
        }
        return largestImage(in: render)
    }

    private static func largestImage(in node: Any) -> URL? {
        var best: (width: Int, url: String)?
        func walk(_ node: Any) {
            if let dictionary = node as? [String: Any] {
                if let urlString = dictionary["url"] as? String,
                   urlString.contains("googleusercontent") || urlString.contains("ggpht")
                    || urlString.contains("ytimg.com") {
                    let width = (dictionary["width"] as? Int) ?? 0
                    if best == nil || width > (best?.width ?? -1) {
                        best = (width, urlString)
                    }
                }
                for value in dictionary.values { walk(value) }
            } else if let array = node as? [Any] {
                for value in array { walk(value) }
            }
        }
        walk(node)
        guard let urlString = best?.url else { return nil }
        return URL(string: Self.upgradedThumbnail(urlString))
    }
}

enum InnerTubeError: LocalizedError {
    case http(Int)
    case malformed

    var errorDescription: String? {
        switch self {
        case .http(let code): return "YouTube Music answered \(code)"
        case .malformed: return "YouTube Music sent something unreadable"
        }
    }
}
