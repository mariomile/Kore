import XCTest

/// Closing a tab from the sidebar's Tabs shelf (Mario 2026-12-20: "lag
/// ovunque, pure nelle microanimazioni di quando chiudo un tab"): the row
/// leaves, Reopen slides in over the page, the page left in front still
/// shows, and Reopen Closed Tab brings the tab back. The springs now belong to the pill
/// alone, so the page swap of the same turn is never animated with it.
final class TabCloseFlowUITests: KoreFlowTestCase {
    func testClosingATabInTheSidebarShowsReopenAndKeepsThePage() {
        let app = launch(["-kore.mac.sidebarTabs", "YES"])
        let page = app.scrollViews["page.scroll"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 30), "the day's page shows")
        menu(app, "New Tab")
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
        XCTAssertTrue(page.exists, "the page left in front still shows")
        // The pill leaves on its own after 6 s, which a slow runner's queries
        // can outlast: the menu's Reopen Closed Tab runs the same action.
        menu(app, "Reopen Closed Tab")
        let back = NSPredicate(format: "count == \(before)")
        expectation(for: back, evaluatedWith: rows)
        waitForExpectations(timeout: 5)
        shot(app, "e2e-tab-close-reopened")
    }
}
