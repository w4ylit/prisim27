import Foundation

/// An album or a single, as a rail on an artist's page.
/// A browse request: the id and the `params` that pick one view of it. Albums and Singles & EPs
/// share one artist-owned id and differ only by `params`, so the id alone is the wrong page.
struct BrowseTarget: Hashable {
    let id: String
    let params: String?
}

struct RemoteAlbum: Identifiable, Hashable {
    let id: String
    let title: String
    /// "2022" or "Single · 2021", straight from the card.
    let subtitle: String
    let artworkURL: URL?
    /// Set by the shelf or page the record came from, which is the reliable answer. A card often
    /// shows only its year, and a year says nothing about being a single.
    var single: Bool? = nil

    var isSingle: Bool {
        single ?? ReleaseKind.isSingleOrEP(subtitle)
    }

    func tagged(single: Bool) -> RemoteAlbum {
        var copy = self
        copy.single = single
        return copy
    }
}

/// What a release shelf or subtitle says it is, read as whole words.
///
/// A substring test for "ep" called "Deep Purple" and "Sleep" EPs, and a test for "single" would
/// have called "Singles" a single only by luck. Splitting on everything that is not a letter or a
/// digit and comparing words is the same test a reader makes.
enum ReleaseKind {
    private static let singleOrEP: Set<String> = ["single", "singles", "ep", "eps"]

    static func isSingleOrEP(_ text: String) -> Bool {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .contains { singleOrEP.contains($0) }
    }
}

/// An artist's page: who it is, what it has made, and the songs that will play when it is
/// pressed.
///
/// The first version modelled the header and the Top songs shelf and dropped everything else —
/// which was honest then and is not a page now. The same response carries the albums and the
/// singles rails, the monthly-listeners line and the subscriber count, and the owner's
/// reference page is built out of exactly those, so all of them are parsed here.
struct RemoteArtist: Hashable {
    let browseID: String
    let name: String
    /// "8.24M monthly listeners", when the header carries it.
    let listeners: String
    /// "2.42M subscribers", from the subscribe button.
    let subscribers: String
    let artworkURL: URL?
    let topSongs: [RemoteTrack]
    let albums: [RemoteAlbum]
    let singles: [RemoteAlbum]
    /// The browse request behind the singles rail's own \"See all\": the whole catalogue of singles
    /// and EPs, which the rail is only the start of. Nil when the page does not offer it.
    var singlesMore: BrowseTarget? = nil
    /// The same for the albums rail: the whole discography of albums. Nil when the page does not
    /// offer it.
    var albumsMore: BrowseTarget? = nil
    /// Whether the signed-in account subscribes to this artist, as the page's subscribe button says.
    /// Nil when the page does not say. An anonymous page always says not subscribed, so the caller
    /// believes it only when there is an account.
    var subscribed: Bool? = nil

    /// The same page with a longer Top songs list. A `let` struct cannot be filled in after the
    /// first browse, and the second browse is a detail of how the page was fetched, not a
    /// property of the page.
    func filling(topSongs songs: [RemoteTrack]) -> RemoteArtist {
        RemoteArtist(
            browseID: browseID,
            name: name,
            listeners: listeners,
            subscribers: subscribers,
            artworkURL: artworkURL,
            topSongs: songs,
            albums: albums,
            singles: singles,
            singlesMore: singlesMore,
            albumsMore: albumsMore,
            subscribed: subscribed
        )
    }

    /// The line under the name: the monthly listeners only. The subscriber count lives on the
    /// subscribe key, so it never takes this line.
    var subtitle: String {
        if !listeners.isEmpty { return listeners }
        // Named, not guessed: the page does not say what it is, so the line says so.
        return "Monthly audience not listed"
    }
}

enum YTArtist {
    /// The page behind a channel id. Same browse endpoint as a collection: the shape of the
    /// answer is decided by the id, not by the URL.
    ///
    /// **The Top songs shelf is only the first five.** YouTube Music puts five rows on the page
    /// and the rest behind the shelf's own "See all", which is a second browse with the id that
    /// button carries. The owner's grid is five rows of four, so a page that stopped at the
    /// shelf had one row in it and looked broken. When the shelf is short the page asks for the
    /// rest of it, once, and only when the button is actually there.
    static func page(browseID: String) async throws -> RemoteArtist {
        let json = try await YTMusicHome.browse(browseID)
        guard let parsed = parse(json, browseID: browseID) else {
            throw InnerTubeError.malformed
        }
        guard parsed.topSongs.count < 20, let more = seeAllSongsID(in: json) else {
            return parsed
        }
        guard let extra = try? await YTMusicHome.browse(more) else { return parsed }

        var seen = Set(parsed.topSongs.map(\.id))
        var songs = parsed.topSongs
        for track in InnerTube.parseTrackRenders(in: extra) where seen.insert(track.id).inserted {
            songs.append(track)
        }
        Trace.mark("artist.seeall +\(songs.count - parsed.topSongs.count) songs")
        return parsed.filling(topSongs: Array(songs.prefix(40)))
    }

    /// Every single and EP the artist has: the list behind the singles rail's own "See all". The
    /// rail shows the first few; this is the whole catalogue of them, and it never includes albums.
    static func allSingles(_ target: BrowseTarget, single: Bool? = nil) async throws -> [RemoteAlbum] {
        let json = try await YTMusicHome.browse(target.id, params: target.params)
        var items: [Any] = []
        collectGridItems(in: json, into: &items)
        var seen = Set<String>()
        return items.compactMap { entry -> RemoteAlbum? in
            guard let item = YTMusicHome.item(from: entry), let id = item.browseID else { return nil }
            guard !RemoteLink.isArtist(id) else { return nil }
            guard seen.insert(id).inserted else { return nil }
            let album = RemoteAlbum(id: id, title: item.title, subtitle: item.subtitle, artworkURL: item.artworkURL)
            return single.map { album.tagged(single: $0) } ?? album
        }
    }

    /// One kind out of a whole catalogue: singles and EPs, or albums. Anything else (a compilation
    /// row, a video) is left out of both.
    static func discography(_ target: BrowseTarget, singles: Bool) async throws -> [RemoteAlbum] {
        let all = try await allSingles(target)
        return all.filter { singles ? $0.isSingle : !$0.isSingle }
    }

    /// The items of every grid on a page. A "See all" page lays its records out as a grid, not as
    /// the carousels the artist page uses, so it needs its own walk.
    private static func collectGridItems(in node: Any, into found: inout [Any]) {
        if let dictionary = node as? [String: Any] {
            if let grid = dictionary["gridRenderer"] as? [String: Any],
               let items = grid["items"] as? [Any] {
                found.append(contentsOf: items)
            }
            for value in dictionary.values {
                collectGridItems(in: value, into: &found)
            }
        } else if let array = node as? [Any] {
            for value in array { collectGridItems(in: value, into: &found) }
        }
    }

    /// The id behind the Top songs shelf's "See all", wherever this response keeps it.
    ///
    /// The shelf has carried the button in three places across the shapes this app has seen —
    /// its own `moreContentButton`, its header's, and a `bottomEndpoint` — so all three are
    /// looked for rather than whichever one happened to be true the day it was written.
    private static func seeAllSongsID(in json: [String: Any]) -> String? {
        var shelves: [(title: String, node: [String: Any])] = []
        collectShelves(in: json, into: &shelves)
        let chosen = shelves.first { $0.title.lowercased().contains("song") }
            ?? shelves.first { !InnerTube.parseTrackRenders(in: $0.node).isEmpty }
        guard let shelf = chosen?.node else { return nil }
        return seeAllID(in: shelf)
    }

    /// The request behind "See all" on the albums shelf: the whole list of albums.
    private static func albumsSeeAll(in json: [String: Any]) -> BrowseTarget? {
        var shelves: [(title: String, node: [String: Any])] = []
        collectShelves(in: json, into: &shelves)
        // The artist page lays its albums and singles out as carousels, not as music shelves.
        collectCarousels(in: json, into: &shelves)
        let shelf = shelves.first { shelf in
            let title = shelf.title.lowercased()
            return title.contains("album") && !ReleaseKind.isSingleOrEP(title)
        }
        guard let node = shelf?.node, let endpoint = seeAllEndpoint(in: node),
              let id = endpoint["browseId"] as? String else { return nil }
        return BrowseTarget(id: id, params: endpoint["params"] as? String)
    }

    /// The request behind "See all" on the singles and EPs shelf. Keeps the `params`, because the
    /// same id without them is the albums grid.
    private static func singlesSeeAll(in json: [String: Any]) -> BrowseTarget? {
        var shelves: [(title: String, node: [String: Any])] = []
        collectShelves(in: json, into: &shelves)
        // The artist page lays its albums and singles out as carousels, not as music shelves.
        collectCarousels(in: json, into: &shelves)
        guard let shelf = shelves.first(where: { ReleaseKind.isSingleOrEP($0.title.lowercased()) })?.node else { return nil }
        guard let endpoint = seeAllEndpoint(in: shelf),
              let id = endpoint["browseId"] as? String else { return nil }
        return BrowseTarget(id: id, params: endpoint["params"] as? String)
    }

    private static func seeAllID(in shelf: [String: Any]) -> String? {
        seeAllEndpoint(in: shelf)?["browseId"] as? String
    }

    /// The browse endpoint behind a shelf's "See all", wherever this response keeps it.
    private static func seeAllEndpoint(in shelf: [String: Any]) -> [String: Any]? {
        let header = shelf["header"] as? [String: Any]
        let candidates: [Any?] = [
            shelf["moreContentButton"],
            header?["musicShelfBasicHeaderRenderer"],
            // A carousel (the artist page's albums and singles) keeps its button in its own header.
            (header?["musicCarouselShelfBasicHeaderRenderer"] as? [String: Any])?["moreContentButton"],
            shelf["bottomEndpoint"],
        ]
        for candidate in candidates {
            guard let node = candidate else { continue }
            if let endpoint = firstBrowseEndpoint(in: node) { return endpoint }
        }
        return nil
    }

    private static func firstBrowseEndpoint(in node: Any) -> [String: Any]? {
        if let dictionary = node as? [String: Any] {
            if let endpoint = dictionary["browseEndpoint"] as? [String: Any],
               let id = endpoint["browseId"] as? String,
               !id.isEmpty {
                return endpoint
            }
            for value in dictionary.values {
                if let found = firstBrowseEndpoint(in: value) { return found }
            }
        } else if let array = node as? [Any] {
            for value in array {
                if let found = firstBrowseEndpoint(in: value) { return found }
            }
        }
        return nil
    }

    /// Pure, so the shape can be settled against a fixture instead of a build.
    static func parse(_ json: [String: Any], browseID: String) -> RemoteArtist? {
        let header = YTMusicHome.headerRenderer(in: json)
        let artwork = header.flatMap { YTMusicHome.thumbnail(in: $0) }
        let albumRail = albums(in: json) { title in
            title.contains("album") && !title.contains("single")
        }.map { $0.tagged(single: false) }
        let singleRail = albums(in: json) { title in
            ReleaseKind.isSingleOrEP(title)
        }.map { $0.tagged(single: true) }
        // A song with no picture of its own takes its album's sleeve, found by name. Never the
        // artist's photograph: that is the picture of the person, not of the record.
        let sleeves = Dictionary(
            (albumRail + singleRail).compactMap { album in album.artworkURL.map { (album.title, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        let topSongs = songs(in: json).map { song in
            song.artworkURL == nil ? song.usingArtwork(sleeves[song.album]) : song
        }
        let lines = artistLines(from: header)

        let name = header.flatMap { YTMusicHome.text(of: $0["title"]) }
            ?? topSongs.first?.artist
            ?? ""
        // A page with neither a name nor a song is not a page; it is an error wearing a
        // page's clothes, and saying so is better than showing four empty states.
        guard !name.isEmpty || !topSongs.isEmpty else { return nil }

        return RemoteArtist(
            browseID: browseID,
            name: name,
            listeners: lines.listeners,
            subscribers: lines.subscribers,
            artworkURL: artwork,
            topSongs: topSongs,
            albums: albumRail,
            singles: singleRail,
            singlesMore: singlesSeeAll(in: json),
            albumsMore: albumsSeeAll(in: json),
            subscribed: subscribedState(in: header)
        )
    }

    /// The subscribe button's own state. It is the account's answer only when the request carried
    /// the account, which is why the caller checks for one first.
    private static func subscribedState(in header: [String: Any]?) -> Bool? {
        guard let button = (header?["subscriptionButton"] as? [String: Any])?["subscribeButtonRenderer"] as? [String: Any] else {
            return nil
        }
        return button["subscribed"] as? Bool
    }

    // MARK: - Header

    /// The two numbers under the name. YouTube Music writes the listeners line in the subtitle
    /// runs and the subscriber count inside the subscribe button, and neither is guaranteed:
    /// a small artist has one, or the other, or a kind where both would be.
    private static func artistLines(from header: [String: Any]?) -> (listeners: String, subscribers: String) {
        guard let header else { return ("", "") }
        var listeners = ""
        var subscribers = ""

        // The listeners line moves between the subtitle and the second subtitle, and its wording has
        // changed from "listeners" to "monthly audience". Both lines are read, and either word counts.
        let words = [
            "listener", "monthly audience", "audience", "oyente", "audiencia", "usuario",
            "auditeur", "hörende", "ascoltatori", "ouvinte",
        ]
        // A dedicated field for the count, where the answer carries one. It is the most exact source,
        // so it is tried first; the subtitle lines are the fallback for every other answer.
        if let dedicated = YTMusicHome.text(of: header["monthlyListenerCount"]), !dedicated.isEmpty {
            listeners = dedicated.lowercased().contains("listener") || dedicated.lowercased().contains("audience")
                ? dedicated
                : dedicated + " monthly listeners"
        }
        for key in ["subtitle", "secondSubtitle"] where listeners.isEmpty {
            if let text = YTMusicHome.text(of: header[key]), !text.isEmpty,
               words.contains(where: { text.lowercased().contains($0) }) {
                listeners = text
            }
        }

        if let button = (header["subscriptionButton"] as? [String: Any])?["subscribeButtonRenderer"] as? [String: Any],
           let count = YTMusicHome.text(of: button["subscriberCountText"]),
           !count.isEmpty {
            subscribers = count
        }
        return (listeners, subscribers)
    }

    // MARK: - Shelves

    /// Every song the page is showing, Top songs first.
    ///
    /// It used to take one shelf, which is why the page's grid had a single row in it: the Top
    /// songs shelf is five rows and the rest of an artist's songs live in their own shelves in
    /// the same response. Titled shelves are read first — the album carousels are also full of
    /// track renders and would otherwise win by accident — and the union is capped at the twenty
    /// the grid can draw.
    private static func songs(in json: [String: Any]) -> [RemoteTrack] {
        var shelves: [(title: String, node: [String: Any])] = []
        collectShelves(in: json, into: &shelves)

        let ordered = shelves.sorted { rank($0.title) < rank($1.title) }
        var seen = Set<String>()
        var found: [RemoteTrack] = []
        for shelf in ordered {
            for track in InnerTube.parseTrackRenders(in: shelf.node) where seen.insert(track.id).inserted {
                found.append(track)
            }
            if found.count >= 20 { break }
        }
        return found
    }

    /// 0 for the shelf the owner is looking for, 1 for any other shelf of songs, 2 for the rest.
    private static func rank(_ title: String) -> Int {
        let lower = title.lowercased()
        if lower.contains("top song") { return 0 }
        if lower.contains("song") { return 1 }
        if lower.contains("video") || lower.contains("live") { return 3 }
        return 2
    }

    private static func collectShelves(in node: Any, into found: inout [(title: String, node: [String: Any])]) {
        if let dictionary = node as? [String: Any] {
            if let shelf = dictionary["musicShelfRenderer"] as? [String: Any] {
                found.append((YTMusicHome.text(of: shelf["title"]) ?? "", shelf))
            }
            for value in dictionary.values { collectShelves(in: value, into: &found) }
        } else if let array = node as? [Any] {
            for value in array { collectShelves(in: value, into: &found) }
        }
    }

    /// One carousel's cards, as albums. The card parser is the home feed's, because the same
    /// `musicTwoRowItemRenderer` carries an album on both pages.
    private static func albums(in json: [String: Any], matching wanted: (String) -> Bool) -> [RemoteAlbum] {
        var rails: [(title: String, node: [String: Any])] = []
        collectCarousels(in: json, into: &rails)

        guard let rail = rails.first(where: { wanted($0.title.lowercased()) }),
              let contents = rail.node["contents"] as? [Any]
        else { return [] }

        var seen = Set<String>()
        return contents.compactMap { entry -> RemoteAlbum? in
            guard let item = YTMusicHome.item(from: entry), let browseID = item.browseID else { return nil }
            // A card whose link is a channel is not a record, whatever the rail is called.
            // An artist's own id in an album rail is how a rail of sleeves opened the artist
            // page instead — the same photograph at the top of the wrong page.
            guard !RemoteLink.isArtist(browseID) else { return nil }
            guard seen.insert(browseID).inserted else { return nil }
            return RemoteAlbum(
                id: browseID,
                title: item.title,
                subtitle: item.subtitle,
                artworkURL: item.artworkURL
            )
        }
    }

    private static func collectCarousels(in node: Any, into found: inout [(title: String, node: [String: Any])]) {
        if let dictionary = node as? [String: Any] {
            if let carousel = dictionary["musicCarouselShelfRenderer"] as? [String: Any],
               let header = carousel["header"] as? [String: Any],
               let basic = header["musicCarouselShelfBasicHeaderRenderer"] as? [String: Any],
               let title = YTMusicHome.text(of: basic["title"]) {
                found.append((title, carousel))
            }
            for value in dictionary.values { collectCarousels(in: value, into: &found) }
        } else if let array = node as? [Any] {
            for value in array { collectCarousels(in: value, into: &found) }
        }
    }
}
