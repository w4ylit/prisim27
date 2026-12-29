import XCTest
@testable import Prism

/// FLAC tags are the one metadata path AVFoundation does not give us, so this
/// parser is on its own. The tests build a real byte stream — marker, STREAMINFO,
/// VORBIS_COMMENT, PICTURE — rather than mocking, because the offsets are the
/// whole risk.
final class FlacTagsTests: XCTestCase {
    // MARK: - Builders

    private func be32(_ value: Int) -> [UInt8] {
        [UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }

    private func le32(_ value: Int) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)]
    }

    private func block(type: Int, last: Bool, payload: [UInt8]) -> [UInt8] {
        let header = (last ? 0x80 : 0x00) | type
        let length = payload.count
        return [UInt8(header), UInt8((length >> 16) & 0xFF), UInt8((length >> 8) & 0xFF), UInt8(length & 0xFF)] + payload
    }

    private func streamInfo(sampleRate: Int, channels: Int, bits: Int, frames: Int) -> [UInt8] {
        var payload = [UInt8](repeating: 0, count: 34)
        // min/max block size and frame sizes are irrelevant to the parser.
        payload[10] = UInt8((sampleRate >> 12) & 0xFF)
        payload[11] = UInt8((sampleRate >> 4) & 0xFF)
        payload[12] = UInt8((sampleRate & 0x0F) << 4) | UInt8(((channels - 1) & 0x07) << 1) | UInt8(((bits - 1) >> 4) & 0x01)
        payload[13] = UInt8(((bits - 1) & 0x0F) << 4) | UInt8((frames >> 32) & 0x0F)
        payload[14] = UInt8((frames >> 24) & 0xFF)
        payload[15] = UInt8((frames >> 16) & 0xFF)
        payload[16] = UInt8((frames >> 8) & 0xFF)
        payload[17] = UInt8(frames & 0xFF)
        return block(type: 0, last: false, payload: payload)
    }

    private func vorbisComment(_ pairs: [(String, String)]) -> [UInt8] {
        var payload: [UInt8] = []
        let vendor = Array("reference libFLAC".utf8)
        payload += le32(vendor.count) + vendor
        payload += le32(pairs.count)
        for (key, value) in pairs {
            let entry = Array("\(key)=\(value)".utf8)
            payload += le32(entry.count) + entry
        }
        return block(type: 4, last: false, payload: payload)
    }

    private func picture(type: Int, bytes: [UInt8], width: Int, height: Int, last: Bool) -> [UInt8] {
        let mime = Array("image/jpeg".utf8)
        let description = Array("cover".utf8)
        var payload: [UInt8] = []
        payload += be32(type)
        payload += be32(mime.count) + mime
        payload += be32(description.count) + description
        payload += be32(width) + be32(height) + be32(24) + be32(0)
        payload += be32(bytes.count) + bytes
        return block(type: 6, last: last, payload: payload)
    }

    private func file(_ blocks: [[UInt8]]) -> Data {
        Data([0x66, 0x4C, 0x61, 0x43] + blocks.flatMap { $0 })
    }

    // MARK: - Tests

    func testReadsStreamInfoAndTags() throws {
        let data = file([
            streamInfo(sampleRate: 96_000, channels: 2, bits: 24, frames: 96_000 * 90),
            vorbisComment([
                ("TITLE", "Teardrop"),
                ("ARTIST", "Massive Attack"),
                ("ALBUM", "Mezzanine"),
                ("TRACKNUMBER", "2/11"),
                ("DATE", "1998-04-20"),
            ]),
            picture(type: 3, bytes: [0xFF, 0xD8, 0xFF, 0x01], width: 600, height: 600, last: true),
        ])

        let info = try XCTUnwrap(FlacTags.parse(data))
        XCTAssertEqual(info.title, "Teardrop")
        XCTAssertEqual(info.artist, "Massive Attack")
        XCTAssertEqual(info.album, "Mezzanine")
        XCTAssertEqual(info.trackNumber, 2)
        XCTAssertEqual(info.year, "1998-04-20")
        XCTAssertEqual(info.sampleRate, 96_000)
        XCTAssertEqual(info.bitDepth, 24)
        XCTAssertEqual(info.channels, 2)
        XCTAssertEqual(try XCTUnwrap(info.duration), 90, accuracy: 0.01)
        XCTAssertEqual(info.picture?.data.count, 4)
        XCTAssertEqual(info.picture?.width, 600)
    }

    func testFrontCoverWinsOverAnEarlierPicture() throws {
        let data = file([
            streamInfo(sampleRate: 44_100, channels: 2, bits: 16, frames: 44_100),
            picture(type: 4, bytes: [0x01], width: 10, height: 10, last: false),
            picture(type: 3, bytes: [0x02, 0x03], width: 500, height: 500, last: true),
        ])
        let info = try XCTUnwrap(FlacTags.parse(data))
        XCTAssertEqual(info.picture?.data.count, 2, "the front cover, not the first picture")
        XCTAssertEqual(info.picture?.width, 500)
    }

    func testTagsWithoutStreamInfoStillParse() throws {
        let data = file([vorbisComment([("title", "Lowercase Key"), ("ARTIST", "Someone")])])
        let info = try XCTUnwrap(FlacTags.parse(data))
        XCTAssertEqual(info.title, "Lowercase Key", "keys are case-insensitive in Vorbis comments")
        XCTAssertNil(info.duration)
    }

    func testReadsReplayGain() throws {
        let data = file([
            streamInfo(sampleRate: 44_100, channels: 2, bits: 16, frames: 44_100),
            vorbisComment([
                ("TITLE", "Everything In Its Right Place"),
                ("REPLAYGAIN_TRACK_GAIN", "-6.42 dB"),
                ("REPLAYGAIN_ALBUM_GAIN", "-6.41 dB"),
                ("REPLAYGAIN_TRACK_PEAK", "0.981293"),
            ]),
        ])
        let info = try XCTUnwrap(FlacTags.parse(data))
        XCTAssertEqual(try XCTUnwrap(info.replayGainTrack), -6.42, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(info.replayGainAlbum), -6.41, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(info.replayGainTrackPeak), 0.981293, accuracy: 0.0001)
    }

    func testGainWithoutUnit() {
        XCTAssertEqual(FlacTags.parseGain("+3.5"), 3.5)
        XCTAssertEqual(FlacTags.parseGain("-2 dB"), -2)
        XCTAssertNil(FlacTags.parseGain("loud"))
    }

    func testRejectsNonFlacData() {
        XCTAssertNil(FlacTags.parse(Data([0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07])))
        XCTAssertNil(FlacTags.parse(Data()))
    }

    func testSurvivesATruncatedBlock() {
        // Length says 400 bytes, the data holds 10: must not crash or read past.
        let truncated = Data([0x66, 0x4C, 0x61, 0x43, 0x84, 0x00, 0x01, 0x90, 0x01, 0x02])
        XCTAssertNil(FlacTags.parse(truncated))
    }
}
