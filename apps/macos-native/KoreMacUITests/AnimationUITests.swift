import XCTest

/// Every animation of the Mac app a click, a key or a menu starts, with the
/// name it fails by when it loses a frame at 120 Hz (MotionCheck). Judge the
/// times on a Release build: a Debug one is several times slower.
///
/// CI's Macs have Reduce Motion on, so the app is asked for the full motion.
final class AnimationUITests: KoreFlowTestCase {
    override func setUp() {
        // One slow animation must not hide the ones after it.
        continueAfterFailure = true
    }

    private func start(_ extra: [String] = []) -> XCUIApplication {
        let app = launch(MotionCheck.arguments + ["-KoreFullMotion", "YES"] + extra)
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "today opens")
        sleep(3)
        return app
    }

    private func button(_ app: XCUIApplication, _ start: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR title BEGINSWITH %@", start, start)).firstMatch
    }

    /// The pointer comes in from the side, as a hand moves it: one that lands
    /// there in one jump does not always count as entering.
    private func enter(_ point: XCUICoordinate) {
        for x in [-60, -4, 0] as [CGFloat] { point.withOffset(CGVector(dx: x, dy: 0)).hover() }
    }

    // MARK: The window

    func testSidebar() {
        let app = start()
        let folders = element(app, "shelf.Folders")
        assertSmooth("Sidebar closes", back: { self.menu(app, "Toggle Sidebar") }) { menu(app, "Toggle Sidebar") }
        XCTAssertFalse(folders.isHittable, "the sidebar is closed")
        assertSmooth("Sidebar opens") { menu(app, "Toggle Sidebar") }
        assertToggles("Sidebar section", folders, shows: element(app, "sidebar.folder.Inbox"), startsOpen: true)
        // Neither holds a folder, so no row moves under the pointer.
        assertSwitches("Sidebar row lights up", element(app, "sidebar.folder.Archive"), element(app, "sidebar.folder.Inbox"))
    }

    func testTabs() {
        let app = start()
        quickOpen(app, "Project Atlas")
        sleep(2)
        assertSmooth("Tab opens", back: { self.menu(app, "Close Tab") }) { menu(app, "New Tab") }
        assertSmooth("Tab changes", back: { self.menu(app, "Show Next Tab") }) { menu(app, "Show Previous Tab") }
        assertSmooth("Tab closes, Reopen shows", back: { self.menu(app, "Reopen Closed Tab") }) { menu(app, "Close Tab") }
    }

    func testTabsInTheSidebar() {
        let app = start(["-kore.mac.sidebarTabs", "YES"])
        // Tabs that went somewhere: the last untouched Today does not close.
        menu(app, "All Notes")
        menu(app, "New Tab")
        menu(app, "Tasks")
        sleep(2)
        let rows = app.staticTexts.matching(identifier: "tabs.row.title"), before = rows.count
        assertSmooth("Tab row closes in the sidebar", back: { self.menu(app, "Reopen Closed Tab") }) { menu(app, "Close Tab") }
        XCTAssertEqual(rows.count, before - 1, "one row left")
    }

    func testQuickOpen() {
        let app = start()
        assertSmooth("Quick Open rises", back: { app.typeKey(.escape, modifierFlags: []) }) { menu(app, "Quick Open…") }
        assertSmooth("Quick Open's selection slides", back: { app.typeKey(.upArrow, modifierFlags: []) }) { app.typeKey(.downArrow, modifierFlags: []) }
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Search notes'")).firstMatch
        XCTAssertTrue(field.exists, "Quick Open shows")
        assertSmooth("Quick Open leaves") { app.typeKey(.escape, modifierFlags: []) }
        XCTAssertFalse(field.exists, "Quick Open is gone")
    }

    /// Trial, to be reverted: the same motions in a window that cannot be moved.
    func testFixedWindow() {
        let app = start(["-KoreFixedWindow", "YES"])
        assertSmooth("Fixed: Quick Open rises", back: { app.typeKey(.escape, modifierFlags: []) }) { menu(app, "Quick Open…") }
        assertSmooth("Fixed: Quick Open leaves") { app.typeKey(.escape, modifierFlags: []) }
        assertSmooth("Fixed: Sidebar closes", back: { self.menu(app, "Toggle Sidebar") }) { menu(app, "Toggle Sidebar") }
        assertSmooth("Fixed: Sidebar opens") { menu(app, "Toggle Sidebar") }
        quickOpen(app, "Project Atlas")
        sleep(2)
        assertSmooth("Fixed: Tab opens", back: { self.menu(app, "Close Tab") }) { menu(app, "New Tab") }
    }

    func testDialogsAndSettings() {
        let app = start()
        assertSmooth("Dialog opens", back: { app.typeKey(.escape, modifierFlags: []) }) { menu(app, "Keyboard Shortcuts") }
        assertSmooth("Dialog closes") { app.typeKey(.escape, modifierFlags: []) }
        assertSmooth("Settings opens", back: { app.typeKey(.escape, modifierFlags: []) }) { menu(app, "Settings…") }
        assertSwitches("Settings changes page", button(app, "Writing"), button(app, "Appearance"))
        assertSmooth("Settings closes") { app.typeKey(.escape, modifierFlags: []) }
        XCTAssertFalse(button(app, "Appearance").exists, "Settings is gone")
    }

    func testWhatsNew() {
        let notes = ProcessInfo.processInfo.environment["KORE_UITEST_RELEASES"] ?? ""
        let app = start(["-KoreReleaseNotes", notes, "-kore.whatsNew.lastSeenVersion", "0.2.0", "-kore.whatsNew.unreadSince", "0.2.0"])
        menu(app, "What’s New in Kore")
        XCTAssertTrue(app.buttons["Next"].firstMatch.waitForExistence(timeout: 10), "What's new has pages")
        sleep(1)
        assertSmooth("What's new turns its page", back: { app.typeKey(.leftArrow, modifierFlags: []) }) { app.typeKey(.rightArrow, modifierFlags: []) }
    }

    // MARK: The day and the note

    func testDaily() {
        let app = start()
        assertSmooth("Next day scrolls in", back: { self.menu(app, "Previous Day") }) { menu(app, "Next Day") }
        menu(app, "Previous Day")
        sleep(2)
        let day = element(app, "onThisDay.toggle")
        reveal(app, day)
        // Opened at the page's foot, its rows scroll into view and the line
        // moves up with them; from there on it stays in its place.
        for _ in 0..<2 { day.click(); sleep(2) }
        assertToggles("On this day", day, shows: element(app, "onThisDay.content"))
        if let month = spot(button(app, "Month view"), "Month zoom") {
            assertSmooth("Month opens", back: { app.typeKey(.escape, modifierFlags: []) }) { month.click() }
            assertSmooth("Month closes") { app.typeKey(.escape, modifierFlags: []) }
        }
        assertSmooth("Versions open", back: { self.menu(app, "Close Version History") }) { menu(app, "Version History") }
        assertSmooth("Versions close") { menu(app, "Close Version History") }
    }

    func testNote() {
        let app = start()
        quickOpen(app, "Pictures flow")
        sleep(3)
        let rail = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Note outline'")).firstMatch
        if let over = spot(rail, "Outline"), let page = spot(app.textViews.firstMatch, "The page") {
            assertSmooth("Outline opens under the pointer", back: { page.hover() }) { enter(over) }
            XCTAssertFalse(rail.exists && rail.isHittable, "the outline takes the dashes' place")
            assertSmooth("Outline closes") { page.hover() }
            enter(over)
            if let section = spot(button(app, "Second section"), "Page goes to a heading") {
                assertSmooth("Page goes to a heading") { section.click() }
            }
        }
    }

    // MARK: Pages

    func testLists() {
        let app = start()
        menu(app, "All Notes")
        sleep(2)
        assertSwitches("List turns into a grid", button(app, "List"), button(app, "Cards"))
        button(app, "Folder flow").click()
        sleep(2)
        button(app, "Cards").click()
        sleep(1)
        if let card = spot(button(app, "Inner, "), "Folder card"), let away = spot(button(app, "List"), "Folder card") {
            assertSmooth("Card lifts under the pointer", back: { away.hover() }) { enter(card) }
        }
        button(app, "List").click()
    }

    func testTasks() {
        let app = start()
        menu(app, "Tasks")
        sleep(2)
        assertSwitches("Tasks view changes", button(app, "Upcoming"), button(app, "Done"))
    }

    func testGraph() {
        let app = start()
        menu(app, "Graph")
        sleep(4)
        guard let fit = spot(button(app, "Show everything"), "Graph fits the window") else { return }
        let map = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        assertSmooth("Graph fits the window", back: { map.scroll(byDeltaX: 200, deltaY: 200) }) { fit.click() }
    }

    func testChat() {
        let app = start()
        menu(app, "Chat")
        sleep(2)
        guard let chip = spot(element(app, "chat.model"), "Models") else { return }
        assertSmooth("Models open", back: { app.typeKey(.escape, modifierFlags: []) }) { chip.click() }
        XCTAssertTrue(element(app, "model-manage").exists, "the models show")
        assertSmooth("Models close") { app.typeKey(.escape, modifierFlags: []) }
        XCTAssertFalse(element(app, "model-manage").exists, "the models are gone")
    }
}
