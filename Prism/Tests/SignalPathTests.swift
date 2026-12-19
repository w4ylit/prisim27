import XCTest
@testable import Prism

final class SignalPathTests: XCTestCase {
    private func track(format: String, rate: Double, bits: Int, ext: String = "flac") -> Track {
        Track(
            url: URL(fileURLWithPath: "/tmp/song.\(ext)"),
            title: "Song",
            artist: "Artist",
            album: "Album",
            duration: 200,
            sampleRate: rate,
            bitDepth: bits,
            bitrateKbps: 0,
            format: format,
            artworkData: nil,
            sizeBytes: 0,
            replayGainTrack: nil,
            replayGainAlbum: nil
        )
    }

    func testCleanFileIsBitPerfect() {
        let path = SignalPath.make(
            track: track(format: "FLAC", rate: 44_100, bits: 16),
            outputRate: 44_100,
            equalizerActive: false,
            replayGainDB: nil
        )
        XCTAssertTrue(path.isBitPerfect)
        XCTAssertEqual(path.blockers, [])
    }

    func testLossyIsNamed() {
        let path = SignalPath.make(
            track: track(format: "AAC", rate: 44_100, bits: 16, ext: "m4a"),
            outputRate: 44_100,
            equalizerActive: false,
            replayGainDB: nil
        )
        XCTAssertFalse(path.isBitPerfect)
        XCTAssertTrue(path.blockers[0].contains("Lossy"))
    }

    func testResamplingIsNamed() {
        let path = SignalPath.make(
            track: track(format: "FLAC", rate: 44_100, bits: 16),
            outputRate: 48_000,
            equalizerActive: false,
            replayGainDB: nil
        )
        XCTAssertTrue(path.blockers.contains { $0.contains("resampled") })
    }

    func testEQAndGainAreBothReported() {
        let path = SignalPath.make(
            track: track(format: "FLAC", rate: 96_000, bits: 24),
            outputRate: 96_000,
            equalizerActive: true,
            replayGainDB: -6.4
        )
        XCTAssertTrue(path.blockers.contains("EQ is active"))
        XCTAssertTrue(path.blockers.contains { $0.contains("ReplayGain -6.4 dB") })
    }

    func testDSDIsNamed() {
        let path = SignalPath.make(
            track: track(format: "DSD", rate: 2_822_400, bits: 1, ext: "dsf"),
            outputRate: 48_000,
            equalizerActive: false,
            replayGainDB: nil
        )
        XCTAssertTrue(path.blockers.contains { $0.contains("DSD file") })
    }
}
