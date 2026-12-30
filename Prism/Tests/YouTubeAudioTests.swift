import XCTest
@testable import Prism

/// The fallback parser is the part of the YouTube path that can be tested without
/// a network, and it is the part that decides what actually plays: an MP4 offer
/// with a plain URL, or nothing.
final class YouTubeAudioTests: XCTestCase {
    private let playerFixture = """
    {
      "playabilityStatus": { "status": "OK" },
      "streamingData": {
        "adaptiveFormats": [
          { "itag": 251, "mimeType": "audio/webm; codecs=\\"opus\\"", "bitrate": 160000,
            "url": "https://rr.googlevideo.com/videoplayback?itag=251" },
          { "itag": 140, "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\"", "bitrate": 129000,
            "url": "https://rr.googlevideo.com/videoplayback?itag=140" },
          { "itag": 139, "mimeType": "audio/mp4; codecs=\\"mp4a.40.5\\"", "bitrate": 48000,
            "url": "https://rr.googlevideo.com/videoplayback?itag=139" },
          { "itag": 141, "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\"", "bitrate": 256000,
            "signatureCipher": "s=XYZ&url=https%3A%2F%2Frr.googlevideo.com%2Fvideoplayback%3Fitag%3D141" }
        ]
      }
    }
    """

    private let refusedFixture = """
    {
      "playabilityStatus": { "status": "LOGIN_REQUIRED", "reason": "Sign in to confirm you are not a bot" }
    }
    """

    private func json(_ text: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    /// WebM is skipped (no demuxer), the ciphered offer is skipped (no signature
    /// solver), and of what remains the highest bitrate wins.
    func testPicksHighestBitrateMP4WithPlainURL() throws {
        let format = try XCTUnwrap(YouTubeAudio.bestAudio(in: json(playerFixture)))
        XCTAssertEqual(format.itag, 140)
        XCTAssertEqual(format.bitrateKbps, 129)
        XCTAssertTrue(format.mimeType.hasPrefix("audio/mp4"))
        XCTAssertEqual(format.url.host, "rr.googlevideo.com")
    }

    /// On a video with a default audio track and a dub, the dub is not what plays, even when
    /// its bitrate is the higher.
    func testDefaultAudioTrackBeatsAHigherBitrateDub() throws {
        let dubbed = """
        {
          "playabilityStatus": { "status": "OK" },
          "streamingData": { "adaptiveFormats": [
            { "itag": 140, "mimeType": "audio/mp4; codecs=\\\"mp4a.40.2\\\"", "bitrate": 129000,
              "audioTrack": { "audioIsDefault": true },
              "url": "https://rr.googlevideo.com/videoplayback?itag=140" },
            { "itag": 140, "mimeType": "audio/mp4; codecs=\\\"mp4a.40.2\\\"", "bitrate": 256000,
              "audioTrack": { "audioIsDefault": false },
              "url": "https://rr.googlevideo.com/videoplayback?dub=1" }
          ] }
        }
        """
        let format = try XCTUnwrap(YouTubeAudio.bestAudio(in: json(dubbed)))
        XCTAssertEqual(format.bitrateKbps, 129)
        XCTAssertEqual(format.url.query, "itag=140")
    }

    /// A response that offers only ciphered audio is not a success.
    func testCipheredOnlyResponseHasNoFormat() throws {
        let onlyCipher = """
        {
          "playabilityStatus": { "status": "OK" },
          "streamingData": { "adaptiveFormats": [
            { "itag": 140, "mimeType": "audio/mp4", "bitrate": 129000,
              "signatureCipher": "s=XYZ&url=https%3A%2F%2Frr.googlevideo.com%2Fvideoplayback" }
          ] }
        }
        """
        XCTAssertNil(YouTubeAudio.bestAudio(in: try json(onlyCipher)))
    }

    /// A refusal must be readable, because it is shown to the listener when both
    /// catalogues fail.
    func testRefusalIsReported() throws {
        let refused = try json(refusedFixture)
        XCTAssertEqual(YouTubeAudio.playability(in: refused), "LOGIN_REQUIRED")
        XCTAssertNil(YouTubeAudio.bestAudio(in: refused))
    }
}
