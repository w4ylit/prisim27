import XCTest
@testable import Prism

/// Host-less logic tests: the formatting rules the UI reads everywhere, and the
/// equalizer data imported from Trop. Compiled straight into the test bundle
/// (no TEST_HOST), so no app launch is needed.
final class FormattingTests: XCTestCase {

    func testTimeUnderAnHour() {
        XCTAssertEqual(Fmt.time(0), "0:00")
        XCTAssertEqual(Fmt.time(7), "0:07")
        XCTAssertEqual(Fmt.time(187), "3:07")
        XCTAssertEqual(Fmt.time(187.6), "3:08")
    }

    func testTimeOverAnHour() {
        XCTAssertEqual(Fmt.time(3764), "1:02:44")
    }

    func testTimeRejectsInvalidInput() {
        XCTAssertEqual(Fmt.time(-5), "0:00")
        XCTAssertEqual(Fmt.time(.infinity), "0:00")
    }

    func testListeningTime() {
        XCTAssertEqual(Fmt.listening(0), "0 m")
        XCTAssertEqual(Fmt.listening(90), "1 m")
        XCTAssertEqual(Fmt.listening(3_600), "1 h")
        XCTAssertEqual(Fmt.listening(3_600 + 12 * 60), "1 h 12 m")
    }

    func testBitrateGrouping() {
        XCTAssertEqual(Fmt.bitrate(320), "320 kbps")
        XCTAssertEqual(Fmt.bitrate(1_411), "1,411 kbps")
        XCTAssertEqual(Fmt.bitrate(2_304), "2,304 kbps")
        XCTAssertEqual(Fmt.bitrate(0), "— kbps")
    }

    func testResolution() {
        XCTAssertEqual(Fmt.resolution(bits: 16, sampleRate: 44_100), "16/44.1")
        XCTAssertEqual(Fmt.resolution(bits: 24, sampleRate: 96_000), "24/96")
        XCTAssertEqual(Fmt.resolution(bits: 0, sampleRate: 48_000), "48")
        XCTAssertEqual(Fmt.resolution(bits: 16, sampleRate: 0), "—")
    }

    func testTechLine() {
        XCTAssertEqual(
            Fmt.techLine(format: "FLAC", bits: 24, sampleRate: 96_000, bitrateKbps: 2_304),
            "FLAC · 24/96 · 2,304 kbps"
        )
        XCTAssertEqual(
            Fmt.techLine(format: "MP3", bits: 0, sampleRate: 44_100, bitrateKbps: 320),
            "MP3 · 44.1 · 320 kbps"
        )
    }

    func testByteSizes() {
        XCTAssertEqual(Fmt.bytes(0), "0 KB")
        XCTAssertEqual(Fmt.bytes(900), "900 B")
        XCTAssertEqual(Fmt.bytes(1024), "1.0 KB")
        XCTAssertEqual(Fmt.bytes(1536), "1.5 KB")
        XCTAssertEqual(Fmt.bytes(12_400_000), "11.8 MB")
        XCTAssertEqual(Fmt.bytes(2_000_000_000), "1.9 GB")
    }

    func testCountsAndPercent() {
        XCTAssertEqual(Fmt.count(1, "song"), "1 song")
        XCTAssertEqual(Fmt.count(47, "song"), "47 songs")
        XCTAssertEqual(Fmt.count(0, "album"), "0 albums")
        XCTAssertEqual(Fmt.percent(0.333), "33%")
        XCTAssertEqual(Fmt.percent(1.4), "100%")
    }

    func testEqualizerPresetsAreWellFormed() {
        XCTAssertEqual(equalizerFrequencies.count, 10)
        for preset in EqualizerPresets.all {
            XCTAssertEqual(preset.gains.count, 10, "\(preset.name) must have ten bands")
            for gain in preset.gains {
                XCTAssertGreaterThanOrEqual(gain, equalizerMinGain)
                XCTAssertLessThanOrEqual(gain, equalizerMaxGain)
            }
        }
        XCTAssertEqual(Set(EqualizerPresets.all.map { $0.id }).count, EqualizerPresets.all.count)
        XCTAssertEqual(EqualizerPresets.preset(id: "flat").gains, Array(repeating: 0, count: 10))
        XCTAssertEqual(EqualizerPresets.preset(id: "missing").id, "flat")
    }
}
