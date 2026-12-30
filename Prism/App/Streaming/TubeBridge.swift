import Foundation
import SwiftyTube

/// Search and page lookup through the SwiftyTube port. Used only while the dev switch
/// (`PortSwitches.shared.swiftyTube`) is on. Off, every caller keeps its own `InnerTube` path.
enum TubeBridge {
    static var isOn: Bool { PortSwitches.shared.swiftyTube }

    /// Search rows for a query. With the switch on, the SwiftyTube parser answers and `kind` picks the
    /// filter. With it off, `InnerTube` answers with `prismFilter`, as before.
    static func rows(_ query: String, kind: RemoteKind?, prismFilter: String?) async throws -> [RemoteSearchItem] {
        // "All" has no filter, and the unfiltered answer spreads its rows over more than one shelf
        // type (the top card's rows are not in the list shelf the SwiftyTube parser reads). Only the
        // card showed. InnerTube's parser walks the whole answer, so it takes "All".
        if isOn && (kind != nil || prismFilter != nil) {
            return try await searchItems(query, kind: kind)
        }
        return try await InnerTube.searchItems(query, filter: prismFilter)
    }

    /// Search rows through SwiftyTube, mapped to Prism's row type.
    static func searchItems(_ query: String, kind: RemoteKind?, limit: Int = 40) async throws -> [RemoteSearchItem] {
        let items = try await PrismMusicSearch.items(query: query, filter: filter(for: kind))
        let rows = Array(items.compactMap(row).prefix(limit))
        Trace.mark("swifty search: \(items.count) items, \(rows.count) rows for \(query.prefix(16))")
        return rows
    }

    private static func filter(for kind: RemoteKind?) -> YouTubeMusicSearchFilter? {
        switch kind {
        case .song: return .songs
        case .album: return .albums
        case .artist: return .artists
        case .playlist: return .playlists
        case .video: return .videos
        case .unknown, nil: return nil
        }
    }

    /// The Explore page through SwiftyTube. Mood tiles are left out for now: they have no screen yet.
    static func discoverSections() async throws -> [DiscoverSection] {
        let sections = try await PrismMusicExplore.sections()
        return sections.enumerated().compactMap { index, section -> DiscoverSection? in
            guard section.kind != .moods else { return nil }
            let items = section.items.compactMap(row)
            guard !items.isEmpty else { return nil }
            return DiscoverSection(id: "\(index)", title: section.title, isCards: section.kind == .cards, items: items)
        }
    }

    /// The personal front page (`YTMusicHome.feed`) as Discover sections. Songs are rows; albums,
    /// artists and playlists are cards that open their page.
    static func discoverSections(from shelves: [HomeShelf]) -> [DiscoverSection] {
        shelves.enumerated().compactMap { index, shelf -> DiscoverSection? in
            let items: [RemoteSearchItem] = shelf.items.map { item in
                if let track = item.remote {
                    return RemoteSearchItem(
                        id: item.id,
                        title: item.title,
                        subtitle: item.subtitle,
                        artworkURL: item.artworkURL,
                        kind: .song,
                        track: track,
                        browseID: nil
                    )
                }
                let browse = item.browseID ?? ""
                let kind: RemoteKind = browse.hasPrefix("UC") ? .artist
                    : browse.hasPrefix("MPRE") ? .album
                    : .playlist
                return RemoteSearchItem(
                    id: item.id,
                    title: item.title,
                    subtitle: item.subtitle,
                    artworkURL: item.artworkURL,
                    kind: kind,
                    track: nil,
                    browseID: item.browseID
                )
            }
            guard !items.isEmpty else { return nil }
            return DiscoverSection(
                id: "home-\(index)",
                title: shelf.title,
                isCards: items.first?.track == nil,
                items: items
            )
        }
    }

    static func row(_ item: YouTubeMusicItem) -> RemoteSearchItem? {
        switch item {
        case .song(let song):
            let artist = song.artists.map(\.name).joined(separator: ", ")
            // A video has no album: its artist is the uploader, and the album is left blank.
            let album = song.isVideo ? "" : (song.album ?? "")
            let artwork = song.thumbnailUrl.flatMap { URL(string: $0) }
            var links: [String: String] = [:]
            for credit in song.artists {
                if let browseId = credit.browseId { links[credit.name] = browseId }
            }
            let track = RemoteTrack(
                id: song.videoId,
                title: song.title,
                artist: artist,
                album: album,
                duration: TimeInterval(song.duration),
                artworkURL: artwork,
                albumID: song.albumId,
                artistID: song.artists.first?.browseId,
                artistLinks: links,
                isExplicit: song.isExplicit,
                isVideo: song.isVideo
            )
            return RemoteSearchItem(
                id: song.videoId,
                title: song.title,
                subtitle: [artist, album].filter { !$0.isEmpty }.joined(separator: " · "),
                artworkURL: artwork,
                kind: song.isVideo ? .video : .song,
                track: track,
                browseID: nil
            )

        case .album(let album):
            let artwork = album.thumbnailUrl.flatMap { URL(string: $0) }
            let by = album.artists.map(\.name).joined(separator: ", ")
            let year = album.year.map { String($0) } ?? ""
            return RemoteSearchItem(
                id: album.browseId,
                title: album.title,
                subtitle: [by, year].filter { !$0.isEmpty }.joined(separator: " · "),
                artworkURL: artwork,
                kind: .album,
                track: nil,
                browseID: album.browseId
            )

        case .artist(let artist):
            return RemoteSearchItem(
                id: artist.browseId,
                title: artist.name,
                subtitle: "Artist",
                artworkURL: artist.thumbnailUrl.flatMap { URL(string: $0) },
                kind: .artist,
                track: nil,
                browseID: artist.browseId
            )

        case .playlist(let playlist):
            return RemoteSearchItem(
                id: playlist.browseId,
                title: playlist.title,
                subtitle: playlist.author ?? "Playlist",
                artworkURL: playlist.thumbnailUrl.flatMap { URL(string: $0) },
                kind: .playlist,
                track: nil,
                browseID: playlist.browseId
            )

        case .podcast, .episode:
            return nil
        }
    }
}
