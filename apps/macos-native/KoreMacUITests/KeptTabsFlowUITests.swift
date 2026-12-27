import XCTest

/// Tabs stay across launches, as on Tauri: a tab opened before quitting is
/// on the tab strip again after the app starts back up.
final class KeptTabsFlowUITests: KoreFlowTestCase {
    func testATabOpenedBeforeQuittingComesBack() {
        let vault = ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? ""
        let app = XCUIApplication()
        // Without -ApplePersistenceIgnoreState: this run keeps its tabs.
        app.launchArguments = ["-KoreVaultPath", vault, "-kore.mac.sidebarTabs", "NO"]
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
