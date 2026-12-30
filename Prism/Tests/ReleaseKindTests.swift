import XCTest
@testable import Prism

/// Words, not substrings: "ep" is an EP in "EP" and in "Singles & EPs", and nowhere else.
final class ReleaseKindTests: XCTestCase {
    func testWholeWordsAreSinglesAndEPs() {
        XCTAssertTrue(ReleaseKind.isSingleOrEP("Single"))
        XCTAssertTrue(ReleaseKind.isSingleOrEP("EP"))
        XCTAssertTrue(ReleaseKind.isSingleOrEP("Singles & EPs"))
        XCTAssertTrue(ReleaseKind.isSingleOrEP("Album • EP • 2016"))
    }

    func testWordsThatContainTheLettersAreNot() {
        XCTAssertFalse(ReleaseKind.isSingleOrEP("Deep Purple"))
        XCTAssertFalse(ReleaseKind.isSingleOrEP("Sleep"))
        XCTAssertFalse(ReleaseKind.isSingleOrEP("Keep it Simple"))
        XCTAssertFalse(ReleaseKind.isSingleOrEP("Album • 2016"))
    }
}
