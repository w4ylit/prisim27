import XCTest

// LyricParser.swift and LyricLine are compiled directly into this target
// (host-less logic tests) — no @testable import of the app needed.
final class LyricParserTests: XCTestCase {

    // MARK: - LRC parsing

    func testParsesBasicTimestamp() {
        let lines = LyricParser.parseLRC("[00:12.50]Hello world")
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].time, 12.5, accuracy: 0.001)
        XCTAssertEqual(lines[0].text, "Hello world")
        XCTAssertTrue(lines[0].isTimed)
    }

    func testParsesMultipleTimestampsOnOneLine() {
        let lines = LyricParser.parseLRC("[00:10.00][00:40.00]Chorus line")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].time, 10, accuracy: 0.001)
        XCTAssertEqual(lines[1].time, 40, accuracy: 0.001)
        XCTAssertTrue(lines.allSatisfy { $0.text == "Chorus line" })
    }

    func testSkipsMetadataLines() {
        let lrc = "[ar:Some Artist]\n[ti:Some Title]\n[00:01.00]Lyric"
        let lines = LyricParser.parseLRC(lrc)
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].text, "Lyric")
        XCTAssertEqual(lines[0].time, 1, accuracy: 0.001)
    }

    func testSupportsCommaDecimalSeparator() {
        let lines = LyricParser.parseLRC("[00:03,50]Hola")
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].time, 3.5, accuracy: 0.001)
    }

    func testSortsLinesByTime() {
        let lrc = "[00:20.00]Second\n[00:05.00]First"
        let lines = LyricParser.parseLRC(lrc)
        XCTAssertEqual(lines.map { $0.text }, ["First", "Second"])
    }

    func testSkipsLinesWithoutText() {
        let lines = LyricParser.parseLRC("[00:01.00]\n[00:02.00]Hi")
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].text, "Hi")
    }

    func testParsesTimestampsWithoutFraction() {
        let minutesAndSeconds = LyricParser.timestamp("01:30")
        XCTAssertNotNil(minutesAndSeconds)
        XCTAssertEqual(minutesAndSeconds ?? -1, 90, accuracy: 0.001)
        XCTAssertNil(LyricParser.timestamp("not-a-time"))
        XCTAssertNil(LyricParser.timestamp("ar:Artist"))
    }

    // MARK: - Plain lyrics

    func testPlainLyricsAreUntimed() {
        let lines = LyricParser.plainLines("One\n\nTwo")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines.allSatisfy { !$0.isTimed })
        XCTAssertEqual(lines.map { $0.text }, ["One", "Two"])
    }

    // MARK: - Active line tracking

    func testActiveIndexForTimedLyrics() {
        let lyrics = [
            LyricLine(time: 0, text: "a"),
            LyricLine(time: 10, text: "b"),
            LyricLine(time: 20, text: "c"),
        ]
        XCTAssertNil(LyricParser.activeIndex(lyrics: lyrics, time: -1))
        XCTAssertEqual(LyricParser.activeIndex(lyrics: lyrics, time: 0), 0)
        XCTAssertEqual(LyricParser.activeIndex(lyrics: lyrics, time: 15), 1)
        XCTAssertEqual(LyricParser.activeIndex(lyrics: lyrics, time: 99), 2)
    }

    func testActiveIndexNilForUntimedLyrics() {
        let lyrics = LyricParser.plainLines("One\nTwo")
        XCTAssertNil(LyricParser.activeIndex(lyrics: lyrics, time: 100))
    }

    // MARK: - Title cleanup for lyric lookup

    func testCleanedTitleStripsFeatAndBrackets() {
        XCTAssertEqual(LyricParser.cleanedTitle("Song (feat. Someone)"), "Song")
        XCTAssertEqual(LyricParser.cleanedTitle("Song (ft. Someone)"), "Song")
        XCTAssertEqual(LyricParser.cleanedTitle("Song [Remix]"), "Song")
        XCTAssertEqual(LyricParser.cleanedTitle("Plain Song"), "Plain Song")
    }
}
