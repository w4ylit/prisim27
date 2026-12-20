import Foundation

/// An artist's page, reduced to what this build draws: who it is, and the songs that will
/// play when the page is pressed.
///
/// YouTube Music answers a channel browse with a header — immersive for the big artists,
/// visual for everyone else — and then a stack of shelves: Top songs, Albums, Singles and
/// EPs, Featured on, Fans might also like. Only the header and the top songs are modelled
/// here. The rest are in the same response, one parse away, and are deliberately not
/// half-drawn: an empty rail is worse than a page that is honest about its size.
struct RemoteArtist: Hashable {
    let browseID: String
    let name: String
    /// The subscriber line when the response carries one, otherwise "Artist".
    let subtitle: String
    let artworkURL: URL?
    let topSongs: [RemoteTrack]
}

enum YTArtist {
    /// The page behind a channel id. Same browse endpoint as a collection: the shape of
    /// the answer is decided by the id, not by the URL.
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

        let name = header.flatMap { YTMusicHome.text(of: $0["title"]) }
            ?? topSongs.first?.artist
            ?? ""
        // A page with neither a name nor a song is not a page; it is an error wearing a
        // page's clothes, and saying so is better than showing four empty states.
        guard !name.isEmpty || !topSongs.isEmpty else { return nil }

        return RemoteArtist(
            browseID: browseID,
            name: name,
            subtitle: subtitle(from: header),
            artworkURL: artwork,
            topSongs: topSongs
        )
    }

    /// "1.2M subscribers" is what a page wants under the name. A header without one —
    /// the smaller artists — still has a kind: "Artist", or the runs the subtitle holds.
    private static func subtitle(from header: [String: Any]?) -> String {
        guard let header else { return "Artist" }
        if let button = (header["subscriptionButton"] as? [String: Any])?["subscribeButtonRenderer"] as? [String: Any],
           let count = YTMusicHome.text(of: button["subscriberCountText"]),
           !count.isEmpty {
            return count
        }
        if let runs = YTMusicHome.text(of: header["subtitle"]), !runs.isEmpty {
            return runs
        }
        return "Artist"
    }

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
}
