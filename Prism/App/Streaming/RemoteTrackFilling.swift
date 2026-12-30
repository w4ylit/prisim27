import Foundation

extension RemoteTrack {
    /// The same song with its artist and album filled in where they were missing.
    ///
    /// A row from a page or a saved mix often has no artist or no album. The player shows the
    /// placeholder until the song resolves, so a blank here reads as "Unknown Artist" with no album.
    /// Only blanks are filled: a name the row already has is kept.
    func filling(artist fallbackArtist: String?, album fallbackAlbum: String?) -> RemoteTrack {
        let ownArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let artistName = (ownArtist.isEmpty || ownArtist == "Unknown Artist")
            ? (fallbackArtist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
            : artist
        let albumName = album.isEmpty ? (fallbackAlbum ?? "") : album
        guard artistName != artist || albumName != album else { return self }
        return RemoteTrack(
            id: id,
            title: title,
            artist: artistName,
            album: albumName,
            duration: duration,
            artworkURL: artworkURL,
            albumID: albumID,
            artistID: artistID,
            artistLinks: artistLinks,
            isExplicit: isExplicit,
            isVideo: isVideo
        )
    }
}
