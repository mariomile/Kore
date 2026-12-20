import XCTest
@testable import Kore_Native

/// Tabs and splits come back after a relaunch (Tauri keeps them): a tab
/// survives JSON with its panes, their history and the tree that tiles them.
@MainActor
final class KeptTabsTests: XCTestCase {
    func testASplitTabRoundTripsWithItsTreeAndHistory() throws {
        var tab = MacTab(route: .today)
        tab.visit(.note("Notes/A.md"))
        let first = tab.focus
        let second = tab.split(first, side: .right, route: .base("Bases/B.base", "Table"))
        tab.focus(second)
        let back = try JSONDecoder().decode(MacTab.self, from: JSONEncoder().encode(tab))
        XCTAssertTrue(back.isWhole)
        XCTAssertEqual(back.tree, tab.tree)
        XCTAssertEqual(back.panes, tab.panes)
        XCTAssertEqual(back.focus, second)
        XCTAssertEqual(back.pane(first)?.back, [.today])
        XCTAssertEqual(back.route, .base("Bases/B.base", "Table"))
    }

    func testADayRouteKeepsItsDate() throws {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let back = try JSONDecoder().decode(MacTab.self, from: JSONEncoder().encode(MacTab(route: .day(day))))
        XCTAssertEqual(back.route, .day(day))
    }
}
