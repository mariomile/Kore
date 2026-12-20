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

    /// A label on the title bar's line (the tab strip, not the page) shows
    /// within `seconds`.
    private func onStrip(_ app: XCUIApplication, _ title: String, within seconds: Double) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            let top = app.windows.firstMatch.frame.minY + 44
            let labels = app.staticTexts.matching(NSPredicate(format: "label == %@", title)).allElementsBoundByIndex
            if labels.contains(where: { $0.frame.minY < top }) { return true }
            usleep(500_000)
        } while Date() < end
        let seen = app.windows.firstMatch.descendants(matching: .any).allElementsBoundByIndex
            .filter { $0.frame.minY < app.windows.firstMatch.frame.minY + 60 && !$0.label.isEmpty }
            .map { "\($0.elementType.rawValue):\($0.label)@\(Int($0.frame.minY))" }
        print("[e2e] strip labels: \(seen.prefix(40))")
        return false
    }
}
