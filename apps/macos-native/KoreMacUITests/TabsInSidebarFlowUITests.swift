import XCTest

/// Tabs in the sidebar (Settings > Appearance): no tab bar, so the page's card
/// takes the title bar's line too (Mario 2026-12-20: the space above stayed
/// empty). Only the sidebar keeps the toggle and arrows by the lights.
final class TabsInSidebarFlowUITests: KoreFlowTestCase {
    func testThePageRisesIntoTheTitleBarLine() {
        let app = launch(["-kore.mac.sidebarTabs", "YES"])
        let window = app.windows.firstMatch
        let page = app.scrollViews["page.scroll"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 30), "the day's page shows")
        sleep(1)
        shot(app, "tabs-in-sidebar")
        print("[e2e] tabs in sidebar: page \(page.frame) window \(window.frame)")
        // The day page insets its date line (44 pt) over the text; under the old
        // empty bar the text began 88 pt down, now 8 + 44.
        XCTAssertLessThan(page.frame.minY - window.frame.minY, 70, "the page starts at the window top gutter, not under an empty bar")
    }
}
