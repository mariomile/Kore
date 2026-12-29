import XCTest

/// Closing a tab from the sidebar's Tabs shelf (Mario 2026-12-20: "lag
/// ovunque, pure nelle microanimazioni di quando chiudo un tab"): the row
/// leaves, Reopen slides in over the page, the tab left in front stays, and
/// Reopen Closed Tab brings the tab back. The springs now belong to the pill
/// alone, so the page swap of the same turn is never animated with it.
final class TabCloseFlowUITests: KoreFlowTestCase {
    func testClosingATabInTheSidebarShowsReopenAndKeepsThePage() {
        let app = launch(["-kore.mac.sidebarTabs", "YES"])
        let page = app.scrollViews["page.scroll"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 30), "the day's page shows")
        // Tabs that went somewhere: closing the last untouched Today is a
        // no-op, and reopening over one replaces it instead of adding a row.
        menu(app, "All Notes")
        menu(app, "New Tab")
        menu(app, "Tasks")
        let rows = app.staticTexts.matching(identifier: "tabs.row.title")
        let front = app.buttons["tabs.close.front"].firstMatch
        XCTAssertTrue(front.waitForExistence(timeout: 10), "the tab in front shows its ×")
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 10), "two tabs in the shelf")
        let before = rows.count
        // The new tab is the one in front.
        front.click()
        let reopen = app.buttons["Reopen tab"].firstMatch
        XCTAssertTrue(reopen.waitForExistence(timeout: 5), "Reopen slides in")
        shot(app, "e2e-tab-close-reopen")
        // The row fades out on the snappy spring, then leaves the shelf.
        expectation(for: NSPredicate(format: "count == \(before - 1)"), evaluatedWith: rows)
        waitForExpectations(timeout: 5)
        let left = app.staticTexts.matching(NSPredicate(format: "identifier == 'tabs.row.title' AND (label == 'All notes' OR value == 'All notes')")).firstMatch
        XCTAssertTrue(left.exists, "the tab left in front is still in the shelf")
        // The pill leaves on its own after 6 s, which a slow runner's queries
        // can outlast: the menu's Reopen Closed Tab runs the same action.
        menu(app, "Reopen Closed Tab")
        let back = NSPredicate(format: "count == \(before)")
        expectation(for: back, evaluatedWith: rows)
        waitForExpectations(timeout: 5)
        shot(app, "e2e-tab-close-reopened")
    }

    /// ⌘W closes the pane, then the tab, never the window: macOS 27 had put its
    /// own Close on those keys.
    func testCommandWClosesThePaneThenTheTab() {
        let app = launch()
        let tabs = app.descendants(matching: .any).matching(identifier: "tab.item")
        let panes = app.buttons.matching(NSPredicate(format: "label == 'Close pane'"))
        menu(app, "All Notes")
        menu(app, "New Tab")
        menu(app, "Tasks")
        expectCount(tabs, 2, "two tabs")
        menu(app, "Split Right")
        expectCount(panes, 2, "two panes")
        XCTAssertTrue(app.menuBars.menuItems["Close Pane"].firstMatch.exists, "the File menu closes the pane")
        app.typeKey("w", modifierFlags: .command)
        expectCount(panes, 0, "⌘W closes the pane")
        expectCount(tabs, 2, "and leaves both tabs")
        XCTAssertTrue(app.menuBars.menuItems["Close Tab"].firstMatch.exists, "the File menu closes the tab")
        XCTAssertTrue(app.menuBars.menuItems["Close Window"].firstMatch.exists, "and the window by its own name")
        app.typeKey("w", modifierFlags: .command)
        expectCount(tabs, 1, "⌘W closes the tab")
        XCTAssertTrue(app.windows.firstMatch.exists, "the window stays")
        XCTAssertEqual(app.windows.firstMatch.title, "All notes", "and goes by the page left in front")
        shot(app, "tab-close-keys")
        app.typeKey("w", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.windows.firstMatch.waitForNonExistence(timeout: 5), "⇧⌘W closes the window")
    }

    private func expectCount(_ query: XCUIElementQuery, _ count: Int, _ step: String) {
        let there = expectation(for: NSPredicate { _, _ in query.count == count }, evaluatedWith: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [there], timeout: 8), .completed, "\(step): \(query.count) of \(count)")
    }
}
