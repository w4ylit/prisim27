import XCTest
@testable import Prism

/// A line that is only music notes is an instrumental stretch: dots from its time until the next line.
final class InstrumentalMarkTests: XCTestCase {
    func testNoteOnlyLineBecomesDotsUntilNextLine() {
        let lines = LyricParser.parseLRC("[00:10.00]First\n[00:20.00]♪\n[00:30.00]Second")
        let doc = LyricsDocument(lines: lines, source: .sidecar)
        XCTAssertEqual(doc.lines.map(\.text), ["First", "", "Second"])
        XCTAssertTrue(doc.lines[1].isTimed)
        XCTAssertEqual(doc.lines[1].time, 20, accuracy: 0.01)
    }

    func testMusicMarkDetection() {
        XCTAssertTrue(LyricParser.isMusicMarkOnly(" ♪ ♫ "))
        XCTAssertFalse(LyricParser.isMusicMarkOnly("♪ Instrumental ♪"))
        XCTAssertFalse(LyricParser.isMusicMarkOnly(""))
    }

    func testUntimedNoteLineIsDropped() {
        let doc = LyricsDocument(lines: [LyricLine(time: 0, text: "♪", isTimed: false)], source: .remote)
        XCTAssertTrue(doc.lines.isEmpty)
    }
}
