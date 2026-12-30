import Foundation

/// One card on Home: a song, an album, a playlist, or a mix.
struct HomeItem: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let artworkURL: URL?
    /// Present when tapping it can start playback directly.
    let videoID: String?
    /// Present when tapping it opens a collection (album, playlist, mix).
    let browseID: String?
    /// The record and its link, when the item came from a source that knows them (a saved mix does).
    var album: String = ""
    var albumID: String? = nil

    var remote: RemoteTrack? {
        guard let videoID else { return nil }
        return RemoteTrack(
            id: videoID,
            title: title,
            artist: SubtitleCredit.names(in: subtitle),
            album: album,
            duration: 0,
            artworkURL: artworkURL,
            albumID: albumID
        )
    }
}

/// One row on Home.
struct HomeShelf: Identifiable, Hashable {
    let id: String
    let title: String
    let items: [HomeItem]
    /// The page behind the shelf's "See all", when YouTube Music offers one.
    var moreBrowseID: String? = nil
    var moreParams: String? = nil
    /// YouTube Music's own id for the section ("FEmusic_listen_again", "FEmusic_quickpicks"...). It
    /// is what Metrolist keys its sections by, because the title is written in the listener's language.
    var sectionID: String? = nil
}

/// A "See all" page: the items it lists, whether as a grid or as a list, and any shelves it holds.
struct SectionPage {
    let items: [HomeItem]
    let shelves: [HomeShelf]
}

/// What a collection page says about itself: the cover, the name, and the two lines of
/// metadata underneath — "Album • Radiohead • 2016", "12 songs • 51 minutes".
struct CollectionHeader: Hashable {
    let title: String
    let subtitle: String
    let detail: String
    let artworkURL: URL?
    /// The artist as the header's strapline states it. Singles often leave the artist out of the
    /// subtitle line, and the row's own artist is the only other place it is written.
    var strapline: String = ""
}

/// The header's two lines, as facts. YouTube Music writes them as runs separated by dots —
/// "Album • Radiohead • 2016" and "12 songs • 51 minutes" — and a page needs the parts, not
/// the sentence: the artist above the title, the year beside the count.
extension CollectionHeader {
    private var parts: [String] {
        subtitle.components(separatedBy: "•")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var detailParts: [String] {
        detail.components(separatedBy: "•")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static let albumKinds = ["album", "single", "ep", "mixtape"]

    /// "Album", "Single", "EP", "Playlist" — YouTube Music states it first.
    var kindLabel: String {
        guard let first = parts.first else { return "" }
        let lower = first.lowercased()
        if CollectionHeader.albumKinds.contains(lower) { return first.capitalized }
        if lower == "playlist" { return first.capitalized }
        return ""
    }

    /// True for the shapes that get the album treatment: a small square cover, an artist's
    /// name, a year.
    var isAlbum: Bool {
        CollectionHeader.albumKinds.contains(kindLabel.lowercased())
    }

    /// The artist, which is whatever sits between the kind and the year.
    var artistName: String {
        if isAlbum {
            let fromSubtitle = parts.first {
                $0.range(of: #"^\d{4}$"#, options: .regularExpression) == nil
                    && !CollectionHeader.albumKinds.contains($0.lowercased())
            } ?? ""
            if !fromSubtitle.isEmpty { return fromSubtitle }
            return strapline
        }
        // A playlist's strapline is its owner, not an artist: only records use it.
        return ""
    }

    var year: String {
        parts.first { $0.range(of: #"^\d{4}$"#, options: .regularExpression) != nil } ?? ""
    }

    /// "12 songs" — the count, not the running time: the running time of an album is a fact
    /// about the phone's clock, the count is a fact about the record.
    var songCount: String {
        detailParts.first { $0.lowercased().contains("song") }
            ?? detailParts.first { $0.lowercased().contains("item") }
            ?? ""
    }

    /// "2016 · 12 songs", or whichever half exists.
    var yearAndCount: String {
        [year, songCount].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// A browsed page: its header, when the response has one, and the tracks.
///
/// The header used to be thrown away, which is why every album page was a bare list of
/// names under whatever the card that opened it happened to say.
struct RemoteCollection: Hashable {
    let header: CollectionHeader?
    let tracks: [RemoteTrack]
}

/// YouTube Music's own home feed, reduced to what this app draws.
///
/// The response is walked rather than addressed by path, for the same reason the
/// search parser is: the nesting differs per shelf type and changes without
/// notice. Every shelf type the feed uses — carousel, card, grid — ends up as a
/// `HomeShelf` with rows of `HomeItem`, and the ones that cannot be reduced are
/// dropped rather than guessed at.
enum YTMusicHome {
    /// The front page.
    static func feed() async throws -> [HomeShelf] {
        let json = try await browse("FEmusic_home")
        return parseShelves(in: json)
    }

    /// A "See all" page. Its items come from a grid or a list, and its shelves from carousels.
    static func sectionPage(browseID: String, params: String? = nil) async throws -> SectionPage {
        let json = try await browse(browseID, params: params)
        return SectionPage(items: listedItems(in: json), shelves: parseShelves(in: json))
    }

    /// A collection behind a card: album, playlist, mix.
    static func collection(browseID: String) async throws -> RemoteCollection {
        let json = try await browse(browseID)
        let pageHeader = header(in: json)
        // Rows on an album page often carry no thumbnail of their own — every row is the
        // same sleeve, so the response does not repeat it. The page's cover is the row's
        // cover, and that is what makes the list a list of records rather than of words.
        let tracks = InnerTube.parseTrackRenders(in: json)
            .map { $0.usingArtwork(pageHeader?.artworkURL) }
        return RemoteCollection(header: pageHeader, tracks: tracks)
    }

    /// A browse page by id: the moods, a collection, or a "See all" list.
    static func moods() async throws -> [HomeItem] {
        let json = try await browse("FEmusic_moods_and_genres")
        var found: [HomeItem] = []
        var seen = Set<String>()
        collectMoodTiles(in: json, into: &found, seen: &seen)
        return found
    }

    // MARK: - Requests

    /// Not private any more: an artist page is the same browse endpoint with a different
    /// id, and duplicating the request would mean two places to keep the client in step.
    static func browse(_ browseID: String, params: String? = nil) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: "https://music.youtube.com/youtubei/v1/browse?key=\(InnerTube.apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.timeoutInterval = 15
        for (field, value) in await YouTubeAuth.headers() {
            request.setValue(value, forHTTPHeaderField: field)
        }
        let scope = await AccountScope.load()
        if let page = scope?.pageId { request.setValue(page, forHTTPHeaderField: "X-Goog-PageId") }
        if let index = scope?.authUser, scope?.signedIn == true {
            request.setValue(index, forHTTPHeaderField: "X-Goog-AuthUser")
        }

        var body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB_REMIX",
                    "clientVersion": InnerTube.clientVersion,
                    "hl": "en",
                    "gl": "US",
                ].merging(VisitorData.current.flatMap { ["visitorData": $0] } ?? [:]) { given, _ in given },
            ],
            "browseId": browseID,
        ]
        if let params = params {
            body["params"] = params
        }
        // The account the page belongs to: without it the feed is the default identity's.
        if let sync = scope?.onBehalfOfUser, var context = body["context"] as? [String: Any] {
            context["user"] = ["onBehalfOfUser": sync]
            body["context"] = context
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw InnerTubeError.http((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InnerTubeError.malformed
        }
        VisitorData.remember(from: json)
        if await YouTubeWrite.hasAccount() {
            TrackRatings.adopt(YouTubeLikes.votes(in: json))
        }
        return json
    }

    // MARK: - Parsing (pure, and tested)

    /// Every shelf the answer contains, in the order it appears.
    static func parseShelves(in json: [String: Any]) -> [HomeShelf] {
        var shelves: [HomeShelf] = []
        var seenTitles = Set<String>()

        func walk(_ node: Any) {
            if let dictionary = node as? [String: Any] {
                // Carousels, the big hero shelf, and grids can all be a section. ytmusicapi reads
                // every row that has contents the same way, so none is skipped here.
                for key in shelfRenderers {
                    if let renderer = dictionary[key] as? [String: Any],
                       let shelf = shelf(from: renderer), !seenTitles.contains(shelf.title.lowercased()) {
                        seenTitles.insert(shelf.title.lowercased())
                        shelves.append(shelf)
                    }
                }
                for value in dictionary.values { walk(value) }
            } else if let array = node as? [Any] {
                for value in array { walk(value) }
            }
        }
        walk(json)
        return shelves
    }

    private static let shelfRenderers = [
        "musicCarouselShelfRenderer",
        "musicImmersiveCarouselShelfRenderer",
        "gridRenderer",
    ]

    /// The header kinds a section can carry its title in.
    private static let headerRenderers = [
        "musicCarouselShelfBasicHeaderRenderer",
        "musicImmersiveHeaderRenderer",
        "gridHeaderRenderer",
    ]

    static func shelf(from carousel: [String: Any]) -> HomeShelf? {
        guard let title = headerTitle(in: carousel), !title.isEmpty else { return nil }
        // A carousel lists its cells under "contents", a grid under "items".
        guard let contents = (carousel["contents"] as? [Any]) ?? (carousel["items"] as? [Any]) else { return nil }

        var items: [HomeItem] = []
        var seen = Set<String>()
        for entry in contents {
            guard let item = item(from: entry), !seen.contains(item.id) else { continue }
            seen.insert(item.id)
            items.append(item)
        }
        guard !items.isEmpty else { return nil }
        let more = moreEndpoint(in: carousel)
        return HomeShelf(
            id: title.lowercased(),
            title: title,
            items: items,
            moreBrowseID: more?.browseID,
            moreParams: more?.params,
            sectionID: sectionID(in: carousel)
        )
    }

    /// The browse id the section's title links to, which names the section for Metrolist too.
    private static func sectionID(in carousel: [String: Any]) -> String? {
        guard let header = carousel["header"] as? [String: Any] else { return nil }
        for key in headerRenderers {
            guard let part = header[key] as? [String: Any],
                  let runs = (part["title"] as? [String: Any])?["runs"] as? [[String: Any]],
                  let endpoint = (runs.first?["navigationEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any],
                  let browseID = endpoint["browseId"] as? String, !browseID.isEmpty
            else { continue }
            return browseID
        }
        return nil
    }

    /// The "See all" endpoint of a carousel's header, if it has one.
    private static func moreEndpoint(in carousel: [String: Any]) -> (browseID: String, params: String?)? {
        guard let header = carousel["header"] as? [String: Any],
              let basic = header["musicCarouselShelfBasicHeaderRenderer"] as? [String: Any],
              let button = (basic["moreContentButton"] as? [String: Any])?["buttonRenderer"] as? [String: Any],
              let endpoint = (button["navigationEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any],
              let browseID = endpoint["browseId"] as? String, !browseID.isEmpty
        else { return nil }
        return (browseID, endpoint["params"] as? String)
    }

    /// The items a "See all" page lists: the cells of its grids and the rows of its lists.
    static func listedItems(in json: [String: Any]) -> [HomeItem] {
        var found: [HomeItem] = []
        var seen = Set<String>()
        func add(_ entries: [Any]) {
            for entry in entries {
                guard let item = item(from: entry), !seen.contains(item.id) else { continue }
                seen.insert(item.id)
                found.append(item)
            }
        }
        func walk(_ node: Any) {
            if let dictionary = node as? [String: Any] {
                // A grid with a title is a shelf in its own right (parseShelves), so it is not listed twice.
                if let grid = dictionary["gridRenderer"] as? [String: Any],
                   let cells = grid["items"] as? [Any],
                   headerTitle(in: grid) == nil {
                    add(cells)
                }
                if let list = dictionary["musicShelfRenderer"] as? [String: Any],
                   let rows = list["contents"] as? [Any] {
                    add(rows)
                }
                for value in dictionary.values { walk(value) }
            } else if let array = node as? [Any] {
                for value in array { walk(value) }
            }
        }
        walk(json)
        return found
    }

    private static func headerTitle(in carousel: [String: Any]) -> String? {
        guard let header = carousel["header"] as? [String: Any] else { return nil }
        for key in headerRenderers {
            if let part = header[key] as? [String: Any], let title = text(of: part["title"]), !title.isEmpty {
                return title
            }
        }
        return nil
    }

    /// Two shapes carry a card: `musicTwoRowItemRenderer` for albums, playlists
    /// and mixes, `musicResponsiveListItemRenderer` for songs.
    static func item(from entry: Any) -> HomeItem? {
        guard let dictionary = entry as? [String: Any] else { return nil }
        if let render = dictionary["musicTwoRowItemRenderer"] as? [String: Any] {
            return twoRowItem(from: render)
        }
        if let render = dictionary["musicResponsiveListItemRenderer"] as? [String: Any] {
            guard let track = InnerTube.track(from: render) else { return nil }
            return HomeItem(
                id: track.id,
                title: track.title,
                subtitle: track.artist,
                artworkURL: track.artworkURL,
                videoID: track.id,
                browseID: nil
            )
        }
        return nil
    }

    static func twoRowItem(from render: [String: Any]) -> HomeItem? {
        guard let title = text(of: render["title"]), !title.isEmpty else { return nil }

        // The subtitle is a list of runs with separators; the first real run is
        // the artist or the shelf that made the card.
        // The names in the subtitle, not its first run: a single's first run is "Single" or "Song",
        // and that word searched as the artist. The first run is kept only when no name is there.
        var subtitle = ""
        if let runs = (render["subtitle"] as? [String: Any])?["runs"] as? [[String: Any]] {
            let texts = runs.compactMap { $0["text"] as? String }
            subtitle = SubtitleCredit.names(in: texts.joined(separator: " • "))
            if subtitle.isEmpty {
                subtitle = texts
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first { !$0.isEmpty && $0 != "•" && $0 != "·" } ?? ""
            }
        }

        // The card's own endpoint, not the one inside its subtitle: a playlist card carries
        // its owner's channel there, and a card that opens its owner is a card that lies.
        let found = InnerTube.endpoints(in: render)
        let videoID = found.videoID
        let browseID = found.browseID
        let id = browseID ?? videoID
        guard let id else { return nil }

        return HomeItem(
            id: id,
            title: title,
            subtitle: subtitle,
            artworkURL: thumbnail(in: render),
            videoID: videoID,
            browseID: browseID
        )
    }

    private static func collectMoodTiles(in node: Any, into found: inout [HomeItem], seen: inout Set<String>) {
        if let dictionary = node as? [String: Any] {
            if let tile = dictionary["musicNavigationButtonRenderer"] as? [String: Any],
               let label = text(of: tile["buttonText"]),
               let browseID = (tile["clickCommand"] as? [String: Any])?["browseEndpoint"] as? [String: Any] {
                let id = browseID["browseId"] as? String ?? ""
                if !label.isEmpty, !id.isEmpty, !seen.contains(label) {
                    seen.insert(label)
                    found.append(HomeItem(id: id, title: label, subtitle: "", artworkURL: nil, videoID: nil, browseID: id))
                }
            }
            for value in dictionary.values { collectMoodTiles(in: value, into: &found, seen: &seen) }
        } else if let array = node as? [Any] {
            for value in array { collectMoodTiles(in: value, into: &found, seen: &seen) }
        }
    }

    /// The header of a browse answer, whichever shape it takes.
    ///
    /// Artists answer with an immersive header (a big picture and a subscribe button),
    /// albums with a responsive one (a square cover, subtitle runs), playlists with a
    /// detail header. The walk finds whichever is there rather than guessing from the
    /// browse id: the id says what the page is, not how it is drawn.
    static func headerRenderer(in node: Any) -> [String: Any]? {
        let keys = [
            "musicImmersiveHeaderRenderer",
            "musicVisualHeaderRenderer",
            "musicResponsiveHeaderRenderer",
            "musicDetailHeaderRenderer",
            "musicHeaderRenderer",
        ]
        if let dictionary = node as? [String: Any] {
            for key in keys {
                if let found = dictionary[key] as? [String: Any] { return found }
            }
            for value in dictionary.values {
                if let found = headerRenderer(in: value) { return found }
            }
        } else if let array = node as? [Any] {
            for value in array {
                if let found = headerRenderer(in: value) { return found }
            }
        }
        return nil
    }

    /// The header's four facts, read through `renderers` so an album, a playlist and a mix
    /// all produce the same struct.
    static func header(in json: [String: Any]) -> CollectionHeader? {
        guard let render = headerRenderer(in: json),
              let title = text(of: render["title"]), !title.isEmpty
        else { return nil }
        return CollectionHeader(
            title: title,
            subtitle: text(of: render["subtitle"]) ?? "",
            detail: text(of: render["secondSubtitle"]) ?? "",
            artworkURL: albumArtwork(in: render),
            strapline: text(of: render["straplineTextOne"]) ?? ""
        )
    }

    /// The picture a collection header shows: its own `thumbnail`, and nothing else. Searching the
    /// whole header took the widest picture in it, and an album's header carries the artist's
    /// avatar beside the artist's name, so the artist's face became the album's cover. No fallback
    /// to the rest of the header: a page without its own picture shows none.
    static func albumArtwork(in render: [String: Any]) -> URL? {
        guard let own = render["thumbnail"] else { return nil }
        return thumbnail(in: ["thumbnail": own])
    }

    static func text(of node: Any?) -> String? {
        guard let dictionary = node as? [String: Any] else { return nil }
        if let simple = dictionary["simpleText"] as? String, !simple.isEmpty { return simple }
        if let runs = dictionary["runs"] as? [[String: Any]] {
            let joined = runs.compactMap { $0["text"] as? String }.joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    static func thumbnail(in render: [String: Any]) -> URL? {
        var best: (width: Int, url: String)?
        func walk(_ node: Any) {
            if let dictionary = node as? [String: Any] {
                if let urlString = dictionary["url"] as? String,
                   urlString.contains("googleusercontent") || urlString.contains("ggpht") {
                    let width = (dictionary["width"] as? Int) ?? 0
                    if best == nil || width > (best?.width ?? -1) { best = (width, urlString) }
                }
                for value in dictionary.values { walk(value) }
            } else if let array = node as? [Any] {
                for value in array { walk(value) }
            }
        }
        walk(render)
        guard let urlString = best?.url else { return nil }
        return URL(string: InnerTube.upgradedThumbnail(urlString))
    }
}

extension RemoteTrack {
    /// The same row with a cover, when the row did not carry one.
    func usingArtwork(_ url: URL?) -> RemoteTrack {
        guard artworkURL == nil, let url else { return self }
        return RemoteTrack(
            id: id,
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            artworkURL: url
        )
    }
}
