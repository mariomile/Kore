import XCTest

/// The sidebar's edge, dragged (Mario 2026-12-22): a narrow column used to
/// slide out of the window's left side, cutting its icons and titles. It
/// fits every width down to its narrowest, then closes to the strip, and the
/// same edge pulls it open again.
final class SidebarResizeFlowUITests: KoreFlowTestCase {
    /// The other flows find the sidebar open at its default width.
    override func tearDown() {
        let app = launchOpen()
        element(app, "sidebar.resize").doubleClick()
        app.terminate()
        super.tearDown()
    }

    func testANarrowSidebarStaysWholeAndKeepsEveryPage() {
        let app = launchOpen()
        narrow(app)
        shot(app, "sidebar-narrow")
        XCTAssertFalse(element(app, "sidebar.nav.Layers").exists, "the last pages leave the row")
        pick(app, "Canvases", from: element(app, "sidebar.nav.more"))
        XCTAssertTrue(element(app, "canvas.new").waitForExistence(timeout: 15), "the ••• opens the pages it holds")
        shot(app, "sidebar-narrow-more-active")
    }

    func testPulledPastItsNarrowestItClosesAndTheEdgeOpensItAgain() {
        var app = launchOpen()
        pull(app, to: 300)
        let wide = edge(app)
        pull(app, to: 60)
        XCTAssertEqual(edge(app), 44, accuracy: 2, "the sidebar closed to its strip")
        XCTAssertFalse(element(app, "sidebar.nav.Pencil").isHittable, "its row is gone")
        shot(app, "sidebar-pulled-shut")
        app.terminate()
        app = launchOpen()
        XCTAssertEqual(edge(app), wide, accuracy: 2, "it opens again as wide as before the drag, after a relaunch too")
        pull(app, to: 60)
        pull(app, to: 320)
        XCTAssertEqual(edge(app), 320, accuracy: 6, "the strip's edge pulls it open")
        XCTAssertTrue(element(app, "sidebar.nav.Layers").exists, "a wide row holds every page")
        shot(app, "sidebar-pulled-open")
    }

    func testTheNarrowSidebarInDark() {
        let app = launchOpen(["-kore.mac.theme", "dark", "-kore.mac.sidebarTabs", "YES"])
        narrow(app)
        shot(app, "sidebar-narrow-dark")
    }

    // MARK: Steps

    private func launchOpen(_ extra: [String] = []) -> XCUIApplication {
        let app = launch(extra)
        XCTAssertTrue(element(app, "sidebar.resize").waitForExistence(timeout: 30), "the sidebar's edge can be dragged")
        if edge(app) < 100 { menu(app, "Toggle Sidebar"); sleep(1) }
        XCTAssertGreaterThan(edge(app), 190, "the sidebar is open")
        return app
    }

    /// Pulls the edge to 170 pt, where the column holds at its narrowest, and checks nothing left the window.
    private func narrow(_ app: XCUIApplication) {
        pull(app, to: 170)
        XCTAssertEqual(edge(app), 200, accuracy: 2, "the column holds at its narrowest")
        let left = app.windows.firstMatch.frame.minX
        for id in ["sidebar.nav.Pencil", "shelf.Tags"] {
            XCTAssertGreaterThanOrEqual(element(app, id).frame.minX, left + 8, "\(id) is inside the window")
        }
        // One axis for the leading icons, one for the trailing controls.
        XCTAssertEqual(element(app, "sidebar.nav.Pencil").frame.midX, left + 24, accuracy: 1, "the first page sits over the rows' icons")
        XCTAssertEqual(element(app, "shelf.Tags").frame.minX, left + 16, accuracy: 1, "a shelf's title starts where the icons do")
        XCTAssertEqual(element(app, "sidebar.nav.more").frame.midX, left + 200 - 24, accuracy: 1, "the ••• sits over the trailing controls")
    }

    /// Where the sidebar ends, from the window's left.
    private func edge(_ app: XCUIApplication) -> CGFloat {
        element(app, "sidebar.resize").frame.midX - app.windows.firstMatch.frame.minX
    }

    private func pull(_ app: XCUIApplication, to x: CGFloat) {
        let start = element(app, "sidebar.resize").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        drag(from: start, to: start.withOffset(CGVector(dx: x - edge(app), dy: 0)))
        sleep(1)
    }
}
