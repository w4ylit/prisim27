import XCTest
@testable import Prism

/// Host-less smoke tests for the shell skeleton. `ShellTab` is compiled into
/// this bundle by project.yml; `Theme` is not, because it imports SwiftUI and
/// the point of this target is to stay free of UI dependencies.
final class ShellTests: XCTestCase {
    func testShellHasFourTabs() {
        XCTAssertEqual(ShellTab.allCases.count, 4)
        XCTAssertEqual(ShellTab.allCases, [.home, .library, .search, .settings])
    }

    func testTabTitles() {
        XCTAssertEqual(ShellTab.home.title, "Home")
        XCTAssertEqual(ShellTab.library.title, "Library")
        XCTAssertEqual(ShellTab.search.title, "Search")
        XCTAssertEqual(ShellTab.settings.title, "Settings")
    }

    func testTabSymbolsAreDistinctAndSystemNamed() {
        let symbols = ShellTab.allCases.map(\.symbol)
        XCTAssertEqual(Set(symbols).count, symbols.count, "two tabs share an SF Symbol")
        for symbol in symbols {
            XCTAssertFalse(symbol.isEmpty)
            // Undotted names only: a typo'd symbol renders as a blank tab.
            XCTAssertFalse(symbol.hasPrefix("."))
        }
    }

    func testTabsRoundTripThroughRawValue() {
        for tab in ShellTab.allCases {
            XCTAssertEqual(ShellTab(rawValue: tab.rawValue), tab)
            XCTAssertEqual(tab.id, tab.rawValue)
        }
    }
}
