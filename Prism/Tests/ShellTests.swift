import XCTest

/// Host-less smoke tests for the shell skeleton (Theme and ShellTab are
/// compiled into this bundle by project.yml).
final class ShellTests: XCTestCase {
    func testShellHasFourTabs() {
        XCTAssertEqual(ShellTab.allCases.count, 4)
    }

    func testTabTitlesAndIcons() {
        XCTAssertEqual(ShellTab.home.title, "Home")
        XCTAssertEqual(ShellTab.search.title, "Search")
        XCTAssertEqual(ShellTab.library.title, "Library")
        XCTAssertEqual(ShellTab.downloads.title, "Downloads")
        XCTAssertEqual(ShellTab.downloads.icon, "arrow.down.circle.fill")
    }

    func testDonorTokens() {
        XCTAssertEqual(Theme.accentHex, "FA2D48")
        XCTAssertEqual(Theme.gutter, 16)
        XCTAssertEqual(Theme.artCorner, 8)
    }
}
