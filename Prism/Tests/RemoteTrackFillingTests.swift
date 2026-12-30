import XCTest
@testable import Prism

/// A row with no artist or album takes the page's, and a row that has its own keeps it.
final class RemoteTrackFillingTests: XCTestCase {
    private func song(artist: String, album: String) -> RemoteTrack {
        RemoteTrack(id: "abc", title: "Song", artist: artist, album: album, duration: 0, artworkURL: nil)
    }

    func testBlankArtistAndAlbumAreFilled() {
        let filled = song(artist: "", album: "").filling(artist: "Radiohead", album: "OK Computer")
        XCTAssertEqual(filled.artist, "Radiohead")
        XCTAssertEqual(filled.album, "OK Computer")
    }

    func testOwnArtistAndAlbumAreKept() {
        let filled = song(artist: "Thom Yorke", album: "Anima").filling(artist: "Radiohead", album: "OK Computer")
        XCTAssertEqual(filled.artist, "Thom Yorke")
        XCTAssertEqual(filled.album, "Anima")
    }

    func testUnknownArtistIsReplaced() {
        let filled = song(artist: "Unknown Artist", album: "").filling(artist: "Radiohead", album: nil)
        XCTAssertEqual(filled.artist, "Radiohead")
        XCTAssertEqual(filled.album, "")
    }

    func testSavedSongWithoutAlbumStillDecodes() throws {
        let old = #"{"id":"v1","title":"T","artist":"A","artwork":null}"#.data(using: .utf8)!
        let song = try JSONDecoder().decode(StoredSong.self, from: old)
        XCTAssertNil(song.album)
        XCTAssertNil(song.homeItem.remote?.albumID)
    }
}
