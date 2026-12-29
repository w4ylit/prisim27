import XCTest
@testable import Prism

/// The lyric parser is the one piece of timing logic that must not regress:
/// line-timed only, no word sweep, no provider chain.
final class LyricParserTests: XCTestCase {

    func testParsesBasicTimestamp() {
        let lines = LyricParser.parseLRC("[00:12.50]Hello world")
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].time, 12.5, accuracy: 0.001)
        XCTAssertEqual(lines[0].text, "Hello world")
        XCTAssertTrue(lines[0].isTimed)
    }

    func testMultipleTimestampsOnOneLine() {
        let lines = LyricParser.parseLRC("[00:10.00][00:40.00]Chorus")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].time, 10, accuracy: 0.001)
        XCTAssertEqual(lines[1].time, 40, accuracy: 0.001)
        XCTAssertEqual(lines[0].text, "Chorus")
        XCTAssertEqual(lines[1].text, "Chorus")
    }

    func testCommaDecimalSeparator() {
        let lines = LyricParser.parseLRC("[00:03,50]Comma")
        XCTAssertEqual(lines.first?.time ?? 0, 3.5, accuracy: 0.001)
    }

    func testMetadataTagsAreSkippedAndEmptyTimedLinesAreBreaks() {
        let lrc = """
        [ar:Someone]
        [ti:Song]
        [00:01.00]First

        [00:02.00]
        [00:03.00]Third
        """
        let lines = LyricParser.parseLRC(lrc)
        XCTAssertEqual(lines.map { $0.text }, ["First", "", "Third"])
    }

    func testLinesAreSortedByTime() {
        let lines = LyricParser.parseLRC("[00:30.00]Later\n[00:05.00]Earlier")
        XCTAssertEqual(lines.map { $0.text }, ["Earlier", "Later"])
    }

    func testPlainLyricsAreUntimed() {
        let lines = LyricParser.plainLines("One\n\nTwo\nThree")
        XCTAssertEqual(lines.map { $0.text }, ["One", "Two", "Three"])
        XCTAssertTrue(lines.allSatisfy { !$0.isTimed })
        XCTAssertTrue(lines.allSatisfy { $0.time == 0 })
    }

    func testActiveIndexWalksTheLines() {
        let lines = LyricParser.parseLRC("[00:10.00]A\n[00:20.00]B\n[00:30.00]C")
        XCTAssertNil(LyricParser.activeIndex(lyrics: lines, time: 5))
        XCTAssertEqual(LyricParser.activeIndex(lyrics: lines, time: 10), 0)
        XCTAssertEqual(LyricParser.activeIndex(lyrics: lines, time: 19.9), 0)
        XCTAssertEqual(LyricParser.activeIndex(lyrics: lines, time: 20), 1)
        XCTAssertEqual(LyricParser.activeIndex(lyrics: lines, time: 999), 2)
    }

    func testActiveIndexIgnoresUntimedLyrics() {
        let lines = LyricParser.plainLines("One\nTwo")
        XCTAssertNil(LyricParser.activeIndex(lyrics: lines, time: 30))
    }

    func testTimestampParsing() {
        XCTAssertEqual(LyricParser.timestamp("00:12.50") ?? -1, 12.5, accuracy: 0.001)
        XCTAssertEqual(LyricParser.timestamp("01:02.03") ?? -1, 62.03, accuracy: 0.001)
        // Three-part (hh:mm:ss) tags are not part of the LRC shape this parser accepts.
        XCTAssertNil(LyricParser.timestamp("01:02:03"))
        XCTAssertNil(LyricParser.timestamp("ar:Someone"))
        XCTAssertNil(LyricParser.timestamp("nonsense"))
    }

    func testCleanedTitleStripsSuffixes() {
        XCTAssertEqual(LyricParser.cleanedTitle("Song (feat. Someone)"), "Song")
        XCTAssertEqual(LyricParser.cleanedTitle("Song (ft. Someone)"), "Song")
        XCTAssertEqual(LyricParser.cleanedTitle("Song [Remix]"), "Song")
        XCTAssertEqual(LyricParser.cleanedTitle("Plain Title"), "Plain Title")
    }

    // MARK: - Backing vocals

    func testBackingLineAttachesToLeadLine() {
        let lrc = "[00:10.00]First line\n[bg:(ooh)]\n[00:14.00]Second line"
        let lines = LyricParser.parseLRC(lrc)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].text, "First line")
        XCTAssertEqual(lines[0].backing, ["(ooh)"])
        XCTAssertEqual(lines[1].text, "Second line")
        XCTAssertTrue(lines[1].backing.isEmpty)
    }

    func testBackingLineIsNeverShownAsOwnLine() {
        let lines = LyricParser.parseLRC("[00:10.00]Lead\n[bg:yeah]")
        XCTAssertEqual(lines.map(\.text), ["Lead"])
    }
}
