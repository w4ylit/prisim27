import XCTest
@testable import Prism

/// Covers that were missing on search and queue rows: video thumbnails on ytimg, and the key a
/// queued track's cover is stored under.
final class ArtworkURLTests: XCTestCase {
    func testVideoThumbnailOnYtimgIsKept() {
        let render: [String: Any] = [
            "thumbnail": [
                "musicThumbnailRenderer": [
                    "thumbnail": ["thumbnails": [["url": "https://i.ytimg.com/vi/abc123/hqdefault.jpg", "width": 480]]]
                ]
            ]
        ]
        XCTAssertEqual(InnerTube.largestThumbnail(in: render)?.absoluteString, "https://i.ytimg.com/vi/abc123/hqdefault.jpg")
    }

    func testPlaceholderKeyIsTheTrackId() {
        // Track.id is the URL path. The cover is prefetched under the key, and the queue reads
        // it under the id, so the two must be the same string.
        let url = URL(string: "prism-pending://track/abc123")
        XCTAssertEqual(StreamCache.placeholderArtworkKey(for: "abc123"), url?.path)
    }
}
