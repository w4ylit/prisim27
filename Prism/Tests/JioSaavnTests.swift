import XCTest
@testable import Prism

/// The JioSaavn layer is three pure functions around one HTTP call, and each of
/// them has already been wrong once in someone else's client: the 320 rewrite,
/// the HTML entities, and the details envelope. So they are pinned.
final class JioSaavnTests: XCTestCase {
    func testUnescapesHTMLEntities() {
        XCTAssertEqual(
            JioSaavn.unescape("Tum Hi Ho (From &quot;Aashiqui 2&quot;)"),
            "Tum Hi Ho (From \"Aashiqui 2\")"
        )
        XCTAssertEqual(JioSaavn.unescape("AC/DC &amp; Friends"), "AC/DC & Friends")
        XCTAssertEqual(JioSaavn.unescape("Nothing to do"), "Nothing to do")
    }

    func testKeepsTheOfferedBitrateWhenThereIsNo320() {
        let url = "https://aac.saavncdn.com/abc/def_96.mp4"
        let picked = JioSaavn.selectBest(decryptedURL: url, supports320: false)
        XCTAssertEqual(picked?.url, url)
        XCTAssertEqual(picked?.kbps, 96, "the catalogue says no 320; do not pretend")
    }

    func testUpgradesTo320OnlyWhenAdmitted() {
        let url = "https://aac.saavncdn.com/abc/def_96.mp4"
        let picked = JioSaavn.selectBest(decryptedURL: url, supports320: true)
        XCTAssertEqual(picked?.url, "https://aac.saavncdn.com/abc/def_320.mp4")
        XCTAssertEqual(picked?.kbps, 320)
    }

    func testDoesNotBreakURLParameters() {
        let url = "https://aac.saavncdn.com/abc/def_160.mp4?x=1&y=2"
        let picked = JioSaavn.selectBest(decryptedURL: url, supports320: true)
        XCTAssertEqual(picked?.url, "https://aac.saavncdn.com/abc/def_320.mp4?x=1&y=2")
    }

    func testUnknownURLIsNeverLabelled() {
        let url = "https://aac.saavncdn.com/abc/def.mp4"
        let picked = JioSaavn.selectBest(decryptedURL: url, supports320: true)
        XCTAssertEqual(picked?.url, url)
        XCTAssertNil(picked?.kbps)
    }

    func testParsesSearchEnvelope() throws {
        let json = """
        { "results": [ {
            "id": "abc123",
            "title": "Tum Hi Ho &amp; Me",
            "image": "https://c.saavncdn.com/x/150x150.jpg",
            "explicit_content": "0",
            "more_info": {
                "album": "Aashiqui 2",
                "duration": "262",
                "encrypted_media_url": "AAAA",
                "320kbps": "true",
                "artistMap": { "primary_artists": [ { "id": "1", "name": "Arijit Singh" } ] }
            }
        } ] }
        """
        let songs = JioSaavn.parseSearch(Data(json.utf8))
        let song = try XCTUnwrap(songs.first)
        XCTAssertEqual(song.id, "abc123")
        XCTAssertEqual(song.title, "Tum Hi Ho & Me")
        XCTAssertEqual(song.artist, "Arijit Singh")
        XCTAssertEqual(song.album, "Aashiqui 2")
        XCTAssertEqual(song.duration, 262)
        XCTAssertTrue(song.supports320)
        XCTAssertFalse(song.isExplicit)
        XCTAssertEqual(song.artworkURL?.absoluteString, "https://c.saavncdn.com/x/500x500.jpg")
    }

    func testParsesDetailsMapKeyedById() throws {
        // The details call answers { "<id>": { ... } }, not { "songs": [...] }.
        let json = """
        { "xyz789": {
            "id": "xyz789",
            "title": "Kesariya",
            "more_info": { "duration": "268", "encrypted_media_url": "BBBB", "320kbps": "false" }
        } }
        """
        let song = try XCTUnwrap(JioSaavn.parseDetails(Data(json.utf8)))
        XCTAssertEqual(song.id, "xyz789")
        XCTAssertEqual(song.title, "Kesariya")
        XCTAssertEqual(song.duration, 268)
    }
}
