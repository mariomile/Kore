import XCTest

/// The sidebar closed and open again, in both looks: only the column in sight
/// takes the pointer, and the page takes it where the sidebar stood.
final class ClosedSidebarFlowUITests: KoreFlowTestCase {
    func testOnlyTheColumnInSightTakesThePointer() {
        for (look, theme) in [("default", "light"), ("flat", "dark")] {
            let app = launch(["-kore.mac.look", look, "-kore.mac.theme", theme, "-kore.mac.sidebar", "YES", "-kore.mac.sidebarTabs", "NO"])
            let page = app.scrollViews["page.scroll"].firstMatch
            let row = element(app, "sidebar.nav.Layers")
            XCTAssertTrue(page.waitForExistence(timeout: 30), "the day's page shows")
            XCTAssertTrue(row.waitForExistence(timeout: 10), "the sidebar shows")
            let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            let rowSpot = CGVector(dx: row.frame.midX - app.windows.firstMatch.frame.minX, dy: row.frame.midY - app.windows.firstMatch.frame.minY)

            app.typeKey("\\", modifierFlags: .command)
            let strip = app.buttons["Show sidebar"].firstMatch
            XCTAssertTrue(strip.waitForExistence(timeout: 5), "the strip takes the sidebar's place")
            XCTAssertTrue(row.waitForNonExistence(timeout: 5), "the closed sidebar is out of reach")
            sleep(1)
            shot(app, "sidebar-closed-\(look)-\(theme)")
            origin.withOffset(rowSpot).click()
            XCTAssertFalse(element(app, "canvas.new").waitForExistence(timeout: 2), "the page, not the closed sidebar, takes the click")

            app.buttons["Canvases"].firstMatch.click()
            XCTAssertTrue(element(app, "canvas.new").waitForExistence(timeout: 10), "the strip's buttons open their page")

            strip.click()
            let daily = element(app, "sidebar.nav.Pencil")
            XCTAssertTrue(daily.waitForExistence(timeout: 5), "the sidebar is back")
            XCTAssertTrue(strip.waitForNonExistence(timeout: 5), "the strip is gone")
            sleep(1)
            shot(app, "sidebar-reopened-\(look)-\(theme)")
            daily.click()
            XCTAssertTrue(page.waitForExistence(timeout: 10), "the sidebar's buttons work again")
            app.terminate()
        }
    }
}
