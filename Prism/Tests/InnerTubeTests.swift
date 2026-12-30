import XCTest
@testable import Prism

/// The InnerTube parser is the fragile part of the streaming client: YouTube
/// changes its response shape without notice. These tests pin the paths that
/// actually matter, against a fixture shaped like a real WEB_REMIX answer.
final class InnerTubeTests: XCTestCase {
    private let fixture = """
    {
      "contents": {
        "sectionListRenderer": {
          "contents": [
            {
              "musicShelfRenderer": {
                "contents": [
                  {
                    "musicResponsiveListItemRenderer": {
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
                      ],
                      "playlistItemData": { "videoId": "t1T4Dk4W1-c" },
                      "thumbnail": { "musicThumbnailRenderer": { "thumbnail": { "thumbnails": [
                        { "url": "https://lh3.googleusercontent.com/small", "width": 60, "height": 60 },
                        { "url": "https://lh3.googleusercontent.com/large", "width": 544, "height": 544 }
                      ] } } }
                    }
                  },
                  {
                    "musicResponsiveListItemRenderer": {
                      "flexColumns": [
                        { "musicResponsiveListItemFlexColumnRenderer": {
                            "text": { "runs": [
                              { "text": "1979",
                                "navigationEndpoint": { "watchEndpoint": { "videoId": "dQw4w9WgXcQ" } } }
                            ] } } },
                        { "musicResponsiveListItemFlexColumnRenderer": {
                            "text": { "runs": [
                              { "text": "Video" },
                              { "text": " • " },
                              { "text": "The Smashing Pumpkins" },
                              { "text": " • " },
                              { "text": "1:02:44" }
                            ] } } }
                      ]
                    }
                  }
                ]
              }
            }
          ]
        }
      }
    }
    """

    private func parsed() throws -> [RemoteTrack] {
        let data = Data(fixture.utf8)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return InnerTube.parseTrackRenders(in: json)
    }

    func testParsesBothItems() throws {
        XCTAssertEqual(try parsed().count, 2)
    }

    func testFullItem() throws {
        let track = try XCTUnwrap(try parsed().first)
        XCTAssertEqual(track.id, "t1T4Dk4W1-c")
        XCTAssertEqual(track.title, "Cherub Rock")
        XCTAssertEqual(track.artist, "The Smashing Pumpkins")
        XCTAssertEqual(track.album, "Siamese Dream")
        XCTAssertEqual(track.duration, 298, accuracy: 0.5)
        XCTAssertEqual(track.artworkURL?.absoluteString, "https://lh3.googleusercontent.com/large")
    }

    func testVideoIDFallsBackToWatchEndpoint() throws {
        let track = try XCTUnwrap(try parsed().last)
        XCTAssertEqual(track.id, "dQw4w9WgXcQ")
        XCTAssertEqual(track.title, "1979")
        XCTAssertEqual(track.duration, 3764, accuracy: 0.5)
        XCTAssertNil(track.artworkURL, "no thumbnail in this item")
        XCTAssertEqual(track.album, "", "only artist and duration were present")
    }

    func testDurationParsing() {
        XCTAssertEqual(InnerTube.seconds(from: "3:45"), 225)
        XCTAssertEqual(InnerTube.seconds(from: "1:02:44"), 3764)
        XCTAssertNil(InnerTube.seconds(from: "0:00"), "zero is not a duration")
        XCTAssertNil(InnerTube.seconds(from: "Song"))
        XCTAssertNil(InnerTube.seconds(from: "4:5x"))
        XCTAssertNil(InnerTube.seconds(from: "-1:00"))
    }

    // MARK: - Up next

    /// The panel is the half that decides what plays next, so its shape is worth
    /// pinning: a wrapper renderer, a title as `simpleText` rather than runs, a
    /// byline with a separator run, and a repeat that must not appear twice.
    private let panelFixture = """
    {
      "contents": {
        "singleColumnMusicWatchNextResultsRenderer": {
          "tabbedRenderer": {
            "watchNextTabbedResultsRenderer": {
              "tabs": [ { "tabRenderer": { "content": {
                "musicQueueRenderer": {
                  "content": { "playlistPanelRenderer": { "contents": [
                    { "playlistPanelVideoRenderer": {
                        "videoId": "SEED0000001",
                        "selected": true,
                        "title": { "runs": [ { "text": "Cherub Rock" } ] },
                        "longBylineText": { "runs": [ { "text": "The Smashing Pumpkins" } ] },
                        "lengthText": { "simpleText": "4:58" }
                    } },
                    { "playlistPanelVideoWrapperRenderer": {
                        "primaryRenderer": { "playlistPanelVideoRenderer": {
                            "videoId": "NEXT0000001",
                            "title": { "runs": [ { "text": "Quiet" } ] },
                            "longBylineText": { "runs": [
                              { "text": "The Smashing Pumpkins" },
                              { "text": " • " },
                              { "text": "Topic" }
                            ] },
                            "lengthText": { "simpleText": "3:41" },
                            "thumbnail": { "thumbnails": [
                              { "url": "https://lh3.googleusercontent.com/a=w60", "width": 60, "height": 60 },
                              { "url": "https://lh3.googleusercontent.com/a=w544", "width": 544, "height": 544 }
                            ] }
                        } }
                    } },
                    { "playlistPanelVideoRenderer": {
                        "videoId": "NEXT0000002",
                        "title": { "simpleText": "Today" },
                        "longBylineText": { "runs": [ { "text": "The Smashing Pumpkins" } ] },
                        "lengthText": { "simpleText": "3:22" }
                    } },
                    { "playlistPanelVideoRenderer": {
                        "videoId": "NEXT0000001",
                        "title": { "runs": [ { "text": "Quiet (again)" } ] }
                    } }
                  ] } }
                }
              } } } ]
            }
          }
        }
      }
    }
    """

    func testPanelParsingKeepsOrderAndDropsRepeats() throws {
        let json = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(panelFixture.utf8)) as? [String: Any]
        )
        let items = InnerTube.parsePanelRenders(in: json)

        XCTAssertEqual(items.map(\.id), ["SEED0000001", "NEXT0000001", "NEXT0000002"])
        // The seed is in the panel; callers drop it, the parser does not guess.
        XCTAssertEqual(items.first?.title, "Cherub Rock")
    }

    func testPanelParsingReadsBylineAndDuration() throws {
        let json = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(panelFixture.utf8)) as? [String: Any]
        )
        let items = InnerTube.parsePanelRenders(in: json)
        let quiet = try XCTUnwrap(items.first { $0.id == "NEXT0000001" })

        // "Artist • Topic" is one byline split into runs: keep the artist.
        XCTAssertEqual(quiet.artist, "The Smashing Pumpkins")
        XCTAssertEqual(quiet.duration, 221, accuracy: 0.5)
        XCTAssertEqual(quiet.artworkURL?.absoluteString, "https://lh3.googleusercontent.com/a=w544")
    }

    /// A title can arrive as `simpleText` instead of runs. It used to be dropped.
    func testPanelParsingAcceptsSimpleTextTitles() throws {
        let json = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(panelFixture.utf8)) as? [String: Any]
        )
        let items = InnerTube.parsePanelRenders(in: json)
        let today = try XCTUnwrap(items.first { $0.id == "NEXT0000002" })
        XCTAssertEqual(today.title, "Today")
        XCTAssertEqual(today.duration, 202, accuracy: 0.5)
    }
}
