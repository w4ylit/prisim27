import XCTest
@testable import Prism

/// The home feed is the widest parser in the app — every shelf type the service
/// uses ends up as the same row of cards — so it is pinned against a fixture
/// shaped like a real answer, including the shapes that must be dropped.
final class YTMusicHomeTests: XCTestCase {
    private let feedFixture = """
    {
      "contents": {
        "singleColumnBrowseResultsRenderer": {
          "tabs": [ { "tabRenderer": { "content": {
            "sectionListRenderer": { "contents": [
              { "musicCarouselShelfRenderer": {
                  "header": { "musicCarouselShelfBasicHeaderRenderer": {
                      "title": { "runs": [ { "text": "Quick picks" } ] } } },
                  "contents": [
                    { "musicResponsiveListItemRenderer": {
                        "playlistItemData": { "videoId": "SONG0000001" },
                        "flexColumns": [
                          { "musicResponsiveListItemFlexColumnRenderer": {
                              "text": { "runs": [ { "text": "Cherub Rock" } ] } } },
                          { "musicResponsiveListItemFlexColumnRenderer": {
                              "text": { "runs": [
                                { "text": "Song" },
                                { "text": " • " },
                                { "text": "The Smashing Pumpkins" },
                                { "text": " • " },
                                { "text": "Siamese Dream" },
                                { "text": " • " },
                                { "text": "4:58" }
                              ] } } }
                        ]
                    } },
                    { "musicTwoRowItemRenderer": {
                        "title": { "runs": [ { "text": "Siamese Dream" } ] },
                        "subtitle": { "runs": [
                          { "text": "The Smashing Pumpkins" },
                          { "text": " • " },
                          { "text": "Album" }
                        ] },
                        "thumbnailRenderer": { "musicThumbnailRenderer": {
                            "thumbnail": { "thumbnails": [
                              { "url": "https://lh3.googleusercontent.com/a=w60", "width": 60, "height": 60 },
                              { "url": "https://lh3.googleusercontent.com/a=w544", "width": 544, "height": 544 }
                            ] } } },
                        "navigationEndpoint": { "browseEndpoint": { "browseId": "MPREb_SIAMESE" } }
                    } }
                  ]
              } },
              { "musicCarouselShelfRenderer": {
                  "header": { "musicCarouselShelfBasicHeaderRenderer": {
                      "title": { "runs": [ { "text": "Mixed for you" } ] } } },
                  "contents": [
                    { "musicTwoRowItemRenderer": {
                        "title": { "runs": [ { "text": "Gish Radio" } ] },
                        "subtitle": { "runs": [ { "text": "Radio" } ] },
                        "navigationEndpoint": { "watchEndpoint": { "videoId": "RADIO000001" } }
                    } }
                  ]
              } },
              { "musicCarouselShelfRenderer": {
                  "header": { "musicCarouselShelfBasicHeaderRenderer": {
                      "title": { "runs": [ { "text": "Quick picks" } ] } } },
                  "contents": [
                    { "musicTwoRowItemRenderer": {
                        "title": { "runs": [ { "text": "Duplicate" } ] },
                        "navigationEndpoint": { "watchEndpoint": { "videoId": "DUPE0000001" } }
                    } }
                  ]
              } },
              { "musicCarouselShelfRenderer": {
                  "header": { "musicCarouselShelfBasicHeaderRenderer": {
                      "title": { "runs": [ { "text": "" } ] } } },
                  "contents": [
                    { "musicTwoRowItemRenderer": {
                        "title": { "runs": [ { "text": "Untitled shelf" } ] },
                        "navigationEndpoint": { "watchEndpoint": { "videoId": "ORPH0000001" } }
                    } }
                  ]
              } }
            ] }
          } } } ]
        }
      }
    }
    """

    private func json(_ text: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    func testShelvesKeepOrderAndDropRepeats() throws {
        let shelves = try YTMusicHome.parseShelves(in: json(feedFixture))
        XCTAssertEqual(shelves.map(\.title), ["Quick picks", "Mixed for you"])
    }

    /// A carousel with no title cannot be drawn, so it is not a shelf.
    func testUntitledShelfIsDropped() throws {
        let shelves = try YTMusicHome.parseShelves(in: json(feedFixture))
        XCTAssertFalse(shelves.contains { $0.title.isEmpty })
        XCTAssertEqual(shelves.count, 2)
    }

    /// A row and an album are different taps: one plays, one opens.
    func testCardsCarryTheRightEndpoint() throws {
        let shelves = try YTMusicHome.parseShelves(in: json(feedFixture))
        let quick = try XCTUnwrap(shelves.first)

        let song = try XCTUnwrap(quick.items.first { $0.videoID == "SONG0000001" })
        XCTAssertNil(song.browseID)
        XCTAssertEqual(song.title, "Cherub Rock")
        XCTAssertEqual(song.subtitle, "The Smashing Pumpkins")
        XCTAssertNotNil(song.remote)

        let album = try XCTUnwrap(quick.items.first { $0.browseID == "MPREb_SIAMESE" })
        XCTAssertNil(album.videoID)
        XCTAssertEqual(album.subtitle, "The Smashing Pumpkins")
        XCTAssertEqual(album.artworkURL?.absoluteString, "https://lh3.googleusercontent.com/a=w544")

        let radio = try XCTUnwrap(shelves.last?.items.first)
        XCTAssertEqual(radio.videoID, "RADIO000001")
    }
}
