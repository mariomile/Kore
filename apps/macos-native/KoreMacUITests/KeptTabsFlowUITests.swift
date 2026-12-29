import XCTest

/// Tabs stay across launches, as on Tauri: a tab opened before quitting is
/// on the tab strip again after the app starts back up.
final class KeptTabsFlowUITests: KoreFlowTestCase {
    func testATabOpenedBeforeQuittingComesBack() {
        let vault = ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? ""
        let app = XCUIApplication()
        // Without -ApplePersistenceIgnoreState: this run keeps its tabs.
        app.launchArguments = ["-KoreVaultPath", vault, "-kore.mac.sidebarTabs", "NO"] + Self.knownWindow
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "the window opens")
        menu(app, "New Tab")
        menu(app, "All Notes")
        XCTAssertTrue(onStrip(app, "All notes", within: 10), "the new tab shows All notes")
        sleep(1)
        app.terminate()

        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "the window opens again")
        XCTAssertTrue(onStrip(app, "All notes", within: 15), "All notes is on the tab strip after the relaunch")
        shot(app, "kept-tabs")
    }

    /// A pinned tab (open-tab-menu.tsx) shrinks to its icon and goes first,
    /// survives Close all and a relaunch, and unpinned can be closed again.
    func testAPinnedTabStaysThroughCloseAllAndARelaunch() {
        let vault = ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? ""
        let app = XCUIApplication()
        app.launchArguments = ["-KoreVaultPath", vault, "-kore.mac.sidebarTabs", "NO"] + Self.knownWindow
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "the window opens")
        for page in ["Tasks", "All Notes"] {
            menu(app, "New Tab")
            menu(app, page)
            sleep(1)
        }
        let tasks = tab(app, "Tasks")
        XCTAssertTrue(tasks.waitForExistence(timeout: 10), "Tasks has its tab")
        let wide = tasks.frame.width
        rightClick(app, tasks)
        app.menuItems["Pin tab"].firstMatch.click()
        XCTAssertTrue(comesTrue(within: 5) { tasks.frame.width < wide / 2 }, "pinned, it is its icon alone")
        XCTAssertLessThan(tasks.frame.minX, tab(app, "All notes").frame.minX, "ahead of the others")
        shot(app, "pinned-tab")

        rightClick(app, tab(app, "All notes"))
        app.menuItems["Close all"].firstMatch.click()
        XCTAssertTrue(tab(app, "All notes").waitForNonExistence(timeout: 5), "Close all closes the others")
        XCTAssertTrue(tasks.exists, "and leaves the pinned one")
        sleep(1)
        app.terminate()

        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "the window opens again")
        XCTAssertTrue(tasks.waitForExistence(timeout: 15), "the pinned tab is back")
        XCTAssertLessThan(tasks.frame.width, wide / 2, "still pinned")
        menu(app, "New Tab")
        rightClick(app, tasks)
        app.menuItems["Unpin tab"].firstMatch.click()
        XCTAssertTrue(comesTrue(within: 5) { tasks.frame.width > wide / 2 }, "unpinned, it has its name again")
        rightClick(app, tasks)
        app.menuItems["Close tab"].firstMatch.click()
        XCTAssertTrue(tasks.waitForNonExistence(timeout: 5), "and closes")
    }

    /// By the tab itself: nothing laid over it may take its place for VoiceOver.
    private func rightClick(_ app: XCUIApplication, _ tab: XCUIElement) { tab.rightClick() }

    private func tab(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "tab.item").matching(NSPredicate(format: "label == %@", title)).firstMatch
    }

    /// A tab on the strip named `title` shows within `seconds`.
    private func onStrip(_ app: XCUIApplication, _ title: String, within seconds: Double) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        let tabs = app.descendants(matching: .any).matching(identifier: "tab.item")
        repeat {
            if tabs.allElementsBoundByIndex.contains(where: { $0.label == title }) { return true }
            usleep(500_000)
        } while Date() < end
        print("[e2e] strip tabs: \(tabs.allElementsBoundByIndex.map(\.label))")
        return false
    }
}
