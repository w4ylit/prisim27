import XCTest
@testable import Prism

/// Parenthetical ad-libs: split out of the lead line, kept in brackets, several joined with commas.
final class BitChordAdlibTests: XCTestCase {
    func testGroupsBecomeOneAdlibWithCommas() {
        let split = BitChordAdlib.split(text: "I love you (yeah) (oh)", words: [])
        XCTAssertEqual(split.text, "I love you")
        XCTAssertEqual(split.adlibs, ["(yeah, oh)"])
    }

    func testCommasInsideBracketsAreKept() {
        let split = BitChordAdlib.split(text: "Hey (you, too)", words: [])
        XCTAssertEqual(split.text, "Hey")
        XCTAssertEqual(split.adlibs, ["(you, too)"])
    }

    func testAllBracketsLineIsLeftAlone() {
        let split = BitChordAdlib.split(text: "(oh oh oh)", words: [])
        XCTAssertEqual(split.text, "(oh oh oh)")
        XCTAssertTrue(split.adlibs.isEmpty)
    }

    func testUnbalancedBracketIsLeftAlone() {
        let split = BitChordAdlib.split(text: "Open (unbalanced", words: [])
        XCTAssertEqual(split.text, "Open (unbalanced")
        XCTAssertTrue(split.adlibs.isEmpty)
    }

    func testLineWithoutBracketsIsUnchanged() {
        let split = BitChordAdlib.split(text: "Plain line", words: [])
        XCTAssertEqual(split.text, "Plain line")
        XCTAssertTrue(split.adlibs.isEmpty)
    }

    func testWordTimedAdlibKeepsTheMainWords() {
        let words = [
            LyricWord(start: 1, end: 1.5, text: "I"),
            LyricWord(start: 2, end: 2.5, text: "(yeah)"),
            LyricWord(start: 3, end: 3.5, text: "love"),
        ]
        let split = BitChordAdlib.split(text: "I (yeah) love", words: words)
        XCTAssertEqual(split.text, "I love")
        XCTAssertEqual(split.words.map(\.text), ["I", "love"])
        XCTAssertEqual(split.adlibs, ["(yeah)"])
    }
}
