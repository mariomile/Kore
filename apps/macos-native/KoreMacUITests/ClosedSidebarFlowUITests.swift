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

    /// Closed with the tabs in it: the page stays where it was, and the
    /// pointer on the window's edge brings the sidebar over it.
    func testTheClosedSidebarComesOutOverThePage() {
        for (look, theme) in [("default", "light"), ("liquid-glass", "dark"), ("flat", "light")] {
            let app = launch(["-kore.mac.look", look, "-kore.mac.theme", theme, "-kore.mac.sidebar", "YES", "-kore.mac.sidebarTabs", "YES"])
            let page = app.scrollViews["page.scroll"].firstMatch, window = app.windows.firstMatch
            let tab = app.staticTexts["tabs.row.title"].firstMatch, strip = app.buttons["Show sidebar"].firstMatch
            XCTAssertTrue(page.waitForExistence(timeout: 30), "the day's page shows")
            XCTAssertTrue(tab.waitForExistence(timeout: 10), "the tabs are in the sidebar")
            let top = page.frame.minY

            app.typeKey("\\", modifierFlags: .command)
            XCTAssertTrue(strip.waitForExistence(timeout: 5), "the strip takes the sidebar's place")
            sleep(1)
            XCTAssertEqual(page.frame.minY, top, accuracy: 1, "the page does not drop")
            XCTAssertFalse(app.descendants(matching: .any)["tab.item"].firstMatch.exists, "no tab goes to the top")
            shot(app, "sidebar-floats-0-closed-\(look)-\(theme)")
            let place = page.frame

            point(window, 300, 300).hover()
            for x in [40, 12, 4] as [CGFloat] { point(window, x, window.frame.height * 0.7).hover() }
            XCTAssertTrue(tab.waitForExistence(timeout: 5), "the sidebar comes out, its tabs in it")
            sleep(1)
            XCTAssertEqual(page.frame, place, "the page under it holds still")
            shot(app, "sidebar-floats-1-over-\(look)-\(theme)")

            point(window, 700, 400).hover()
            XCTAssertTrue(strip.waitForExistence(timeout: 5), "it goes once the pointer has left it")

            for x in [40, 12, 4] as [CGFloat] { point(window, x, window.frame.height * 0.7).hover() }
            let notes = element(app, "sidebar.nav.Note")
            XCTAssertTrue(notes.waitForExistence(timeout: 5), "it comes back")
            notes.click()
            XCTAssertTrue(strip.waitForExistence(timeout: 5), "a page opened from it puts it away")
            sleep(1)
            shot(app, "sidebar-floats-2-notes-\(look)-\(theme)")

            point(window, 300, 300).hover()
            for x in [40, 12, 4] as [CGFloat] { point(window, x, window.frame.height * 0.7).hover() }
            XCTAssertTrue(tab.waitForExistence(timeout: 5), "and again")
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(strip.waitForExistence(timeout: 5), "Escape puts it away")

            point(window, 300, 300).hover()
            for x in [40, 12, 4] as [CGFloat] { point(window, x, window.frame.height * 0.7).hover() }
            XCTAssertTrue(tab.waitForExistence(timeout: 5))
            app.typeKey("\\", modifierFlags: .command)
            sleep(1)
            point(window, 700, 400).hover()
            sleep(1)
            XCTAssertTrue(tab.exists, "\u{2318}\\ keeps it open")
            shot(app, "sidebar-floats-3-kept-\(look)-\(theme)")
            app.terminate()
        }
    }

    /// The pages' own titles start after the toggle and the arrows.
    func testNoTitleStandsUnderTheWindowsControls() {
        let app = launch(["-kore.mac.look", "default", "-kore.mac.theme", "light", "-kore.mac.sidebar", "YES", "-kore.mac.sidebarTabs", "YES"])
        let window = app.windows.firstMatch, forward = app.buttons["Forward"].firstMatch, strip = app.buttons["Show sidebar"].firstMatch
        XCTAssertTrue(forward.waitForExistence(timeout: 30))
        app.typeKey("\\", modifierFlags: .command)
        XCTAssertTrue(strip.waitForExistence(timeout: 5), "the sidebar closes")
        for (page, title) in [("All Notes", "All notes"), ("Tasks", "Tasks"), ("Graph", "Graph"), ("Canvases", "Canvases"), ("Live Pages", "Live pages"),
                              ("Bases", "Bases"), ("Insights", "Insights"), ("Activity", "Activity"), ("Recently Deleted", "Recently deleted")] {
            menu(app, page)
            sleep(2)
            XCTAssertTrue(strip.exists, "the sidebar stays closed")
            shot(app, "sidebar-floats-title-\(page)")
            let words = app.staticTexts.matching(NSPredicate(format: "value == %@ OR label == %@", title, title)).allElementsBoundByIndex
                .filter { $0.frame.minY < window.frame.minY + 60 && $0.frame.height > 0 }
            XCTAssertFalse(words.isEmpty, "\(title) has its title")
            for word in words { XCTAssertGreaterThan(word.frame.minX, forward.frame.maxX, "\(title) starts after the arrows") }
        }
        menu(app, "Chat")
        sleep(1)
        shot(app, "sidebar-floats-title-Chat")
        menu(app, "Split Right")
        sleep(2)
        shot(app, "sidebar-floats-title-split")
    }

    private func point(_ window: XCUIElement, _ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }
}
