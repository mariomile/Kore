import XCTest
@testable import Kore_Native

/// Pinned tabs lead the strip and outlive every way of closing many tabs at
/// once (Tauri's open-tabs-provider.tsx).
@MainActor
final class PinnedTabsTests: XCTestCase {
    private var session: MacSession!

    /// Daily notes, All notes, Tasks, Graph: Graph in front.
    override func setUp() async throws {
        session = MacSession()
        session.close(session.closable)
        session.go(.today)
        for route in [MacRoute.allNotes, .tasks, .graph] { session.newTab(route) }
        XCTAssertEqual(routes, [.today, .allNotes, .tasks, .graph])
    }

    private var routes: [MacRoute] { session.tabs.map(\.route) }
    private func id(_ route: MacRoute) -> MacTab.ID { session.tabs.first { $0.route == route }!.id }

    func testAPinnedTabGoesFirstAndTheOneInFrontStays() {
        session.togglePin(id(.tasks))
        XCTAssertEqual(routes, [.tasks, .today, .allNotes, .graph])
        XCTAssertEqual(session.route, .graph)
        session.select(id(.tasks))
        session.newTab(.insights)
        XCTAssertEqual(routes, [.tasks, .insights, .today, .allNotes, .graph], "a new tab never lands among the pinned")
        session.moveTab(id(.graph), to: id(.tasks))
        XCTAssertEqual(routes.first, .tasks, "nor does a dragged one")
        session.togglePin(id(.tasks))
        XCTAssertFalse(session.tabs.contains(where: \.isPinned))
    }

    func testCloseToTheRightKeepsThePinnedAndTheTabItself() {
        session.togglePin(id(.graph))
        session.select(id(.tasks))
        session.close(session.closable(rightOf: id(.today)), then: id(.today))
        XCTAssertEqual(routes, [.graph, .today])
        XCTAssertEqual(session.route, .today, "the tab whose menu it was comes to the front")
        session.reopenClosedTab()
        session.reopenClosedTab()
        XCTAssertEqual(routes, [.graph, .today, .allNotes, .tasks], "each comes back to its place")
    }

    func testCloseAllLeavesThePinnedElseToday() {
        session.togglePin(id(.allNotes))
        session.close(session.closable)
        XCTAssertEqual(routes, [.allNotes])
        session.togglePin(id(.allNotes))
        session.close(session.closable)
        XCTAssertEqual(routes, [.today])
    }

    func testAPinIsKeptAndTabsKeptWithoutOneStillOpen() throws {
        var tab = MacTab(route: .tasks)
        let old = try JSONEncoder().encode(tab)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("pinned"))
        XCTAssertFalse(try JSONDecoder().decode(MacTab.self, from: old).isPinned)
        tab.isPinned = true
        XCTAssertTrue(try JSONDecoder().decode(MacTab.self, from: JSONEncoder().encode(tab)).isPinned)
    }

    /// The middle button closes the tab it is pressed and let go on.
    func testAMiddleClickIsAPressAndAReleaseOnOneTab() {
        let first = MiddleClick.Listener(), second = MiddleClick.Listener()
        var closed: [String] = [], covered = false
        first.action = { closed.append("first") }
        second.action = { closed.append("second") }
        first.covered = { covered }
        for (down, overFirst) in [(true, true), (false, false)] {
            _ = first.takes(down: down, here: overFirst)
            _ = second.takes(down: down, here: !overFirst)
        }
        XCTAssertEqual(closed, [], "pressed on one tab and let go on another")
        XCTAssertTrue(first.takes(down: true, here: true))
        XCTAssertTrue(first.takes(down: false, here: true))
        XCTAssertEqual(closed, ["first"])
        XCTAssertFalse(first.takes(down: false, here: true), "a release alone is no click")
        covered = true
        XCTAssertFalse(first.takes(down: true, here: true), "a dialog stands over the tab")
        XCTAssertFalse(first.takes(down: false, here: true))
        XCTAssertEqual(closed, ["first"])
    }
}
