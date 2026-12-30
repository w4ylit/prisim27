import XCTest
@testable import Prism

/// Parenthetical ad-libs: split out of the lead line, kept in brackets, several joined with commas.
final class AdlibTests: XCTestCase {
    func testGroupsBecomeOneAdlibWithCommas() {
        let split = Adlib.split(text: "I love you (yeah) (oh)", words: [])
        XCTAssertEqual(split.text, "I love you")
        XCTAssertEqual(split.adlibs, ["(yeah, oh)"])
    }

    func testCommasInsideBracketsAreKept() {
        let split = Adlib.split(text: "Hey (you, too)", words: [])
        XCTAssertEqual(split.text, "Hey")
        XCTAssertEqual(split.adlibs, ["(you, too)"])
    }

    func testAllBracketsLineIsLeftAlone() {
        let split = Adlib.split(text: "(oh oh oh)", words: [])
        XCTAssertEqual(split.text, "(oh oh oh)")
        XCTAssertTrue(split.adlibs.isEmpty)
    }

    func testUnbalancedBracketIsLeftAlone() {
        let split = Adlib.split(text: "Open (unbalanced", words: [])
        XCTAssertEqual(split.text, "Open (unbalanced")
        XCTAssertTrue(split.adlibs.isEmpty)
    }

    func testLineWithoutBracketsIsUnchanged() {
        let split = Adlib.split(text: "Plain line", words: [])
        XCTAssertEqual(split.text, "Plain line")
        XCTAssertTrue(split.adlibs.isEmpty)
    }

    func testDocumentSplitsAdlibsForEveryStyle() {
        let document = LyricsDocument(
            lines: [LyricLine(time: 1, text: "I love you (yeah)")],
            source: .sidecar
        )
        XCTAssertEqual(document.lines.first?.text, "I love you")
        XCTAssertEqual(document.lines.first?.backing, ["(yeah)"])
    }

    func testWordTimedAdlibKeepsTheMainWords() {
        let words = [
            LyricWord(start: 1, end: 1.5, text: "I"),
            LyricWord(start: 2, end: 2.5, text: "(yeah)"),
            LyricWord(start: 3, end: 3.5, text: "love"),
        ]
        let split = Adlib.split(text: "I (yeah) love", words: words)
        XCTAssertEqual(split.text, "I love")
        XCTAssertEqual(split.words.map(\.text), ["I", "love"])
        XCTAssertEqual(split.adlibs, ["(yeah)"])
    }

    func testEnhancedLRCKeepsWordTimes() {
        let lines = LyricParser.parseLRC("[00:01.00]<00:01.00>I <00:01.50>love <00:02.00>you")
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines.first?.text, "I love you")
        XCTAssertEqual(lines.first?.words.map(\.text), ["I", "love", "you"])
        XCTAssertEqual(lines.first?.words.first?.start ?? -1, 1.0, accuracy: 0.001)
        XCTAssertEqual(lines.first?.words.first?.end ?? -1, 1.5, accuracy: 0.001)
    }

    func testPlainLRCHasNoWords() {
        let lines = LyricParser.parseLRC("[00:01.00]I love you")
        XCTAssertEqual(lines.first?.words.isEmpty, true)
    }
}
