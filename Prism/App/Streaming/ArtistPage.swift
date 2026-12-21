import Foundation

/// An album or a single, as a rail on an artist's page.
struct RemoteAlbum: Identifiable, Hashable {
    let id: String
    let title: String
    /// "2022" or "Single · 2021", straight from the card.
    let subtitle: String
    let artworkURL: URL?

    var isSingle: Bool {
        let lower = subtitle.lowercased()
        return lower.contains("single") || lower.contains("ep")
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

    /// The line under the name: listeners if there are any, then the subscriber count.
    var subtitle: String {
        if !listeners.isEmpty { return listeners }
        if !subscribers.isEmpty { return subscribers }
        return "Artist"
    }
}

enum YTArtist {
    /// The page behind a channel id. Same browse endpoint as a collection: the shape of the
    /// answer is decided by the id, not by the URL.
    static func page(browseID: String) async throws -> RemoteArtist {
        let json = try await YTMusicHome.browse(browseID)
        guard let page = parse(json, browseID: browseID) else {
            throw InnerTubeError.malformed
        }
        return page
    }

    /// Pure, so the shape can be settled against a fixture instead of a build.
    static func parse(_ json: [String: Any], browseID: String) -> RemoteArtist? {
        let header = YTMusicHome.headerRenderer(in: json)
        let artwork = header.flatMap { YTMusicHome.thumbnail(in: $0) }
        let topSongs = songs(in: json).map { $0.usingArtwork(artwork) }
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
            albums: albums(in: json) { title in
                title.contains("album") && !title.contains("single")
            },
            singles: albums(in: json) { title in
                title.contains("single") || title.hasSuffix("eps") || title.contains("ep")
            }
        )
    }

    // MARK: - Header

    /// The two numbers under the name. YouTube Music writes the listeners line in the subtitle
    /// runs and the subscriber count inside the subscribe button, and neither is guaranteed:
    /// a small artist has one, or the other, or a kind where both would be.
    private static func artistLines(from header: [String: Any]?) -> (listeners: String, subscribers: String) {
        guard let header else { return ("", "") }
        var listeners = ""
        var subscribers = ""

        if let text = YTMusicHome.text(of: header["subtitle"]), !text.isEmpty {
            let lower = text.lowercased()
            let words = ["listener", "oyente", "usuario", "auditeur", "hörende", "ascoltatori", "ouvinte"]
            if words.contains(where: { lower.contains($0) }) {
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

    /// The Top songs shelf. Titled shelves come first, because the album carousels in the
    /// same response are also full of track renders and whichever is found first would
    /// otherwise win by accident.
    private static func songs(in json: [String: Any]) -> [RemoteTrack] {
        var shelves: [(title: String, node: [String: Any])] = []
        collectShelves(in: json, into: &shelves)

        let named = shelves.first { shelf in
            shelf.title.lowercased().contains("song")
        }
        let chosen = named ?? shelves.first { !InnerTube.parseTrackRenders(in: $0.node).isEmpty }
        guard let chosen else { return [] }
        return InnerTube.parseTrackRenders(in: chosen.node)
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
