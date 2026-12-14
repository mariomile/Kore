import XCTest

/// The screens the design system touches, as `$KORE_SHOTS/<KORE_TAG>-<screen>-<light|dark>.png`,
/// for the before/after pages. Synthetic vault only (ci/make-vault.py).
///
///     TEST_RUNNER_KORE_VAULT=<vault> TEST_RUNNER_KORE_SHOTS=<dir> TEST_RUNNER_KORE_TAG=before \
///       TEST_RUNNER_KORE_SCHEME=light xcodebuild test -only-testing:KoreNativeUITests/DesignShotsTests
final class DesignShotsTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = true
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-KoreDemoChat", "YES", "-chat.name", "Mario",
                               "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        p(1.5)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ screen: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let tag = env["KORE_TAG"] ?? "shot"
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(screen)-\(scheme).png"))
    }

    private func tap(_ label: String) {
        let button = app.buttons[label].firstMatch
        let item = button.exists ? button : app.staticTexts[label].firstMatch
        for _ in 0..<5 where !(item.exists && item.isHittable) { app.swipeUp(); p(0.3) }
        if item.waitForExistence(timeout: 4) { item.tap() }
        p(1.0)
    }

    private func close() {
        let x = app.buttons["Close"].firstMatch
        if x.exists { x.tap() } else { app.swipeDown(velocity: .fast) }
        p(0.8)
    }

    private func back() {
        let custom = app.buttons["Back"].firstMatch
        if custom.exists && custom.isHittable { custom.tap() } else if app.navigationBars.buttons.firstMatch.exists { app.navigationBars.buttons.element(boundBy: 0).tap() }
        p(0.8)
    }

    func testScreens() {
        shot("daily")

        tap("Notes")
        shot("notes-home")
        tap("All notes")
        shot("all-notes")
        tap("Sort")
        shot("sort-sheet")
        close()
        tap("Filter")
        shot("filter-sheet")
        close()
        tap("Folders")
        shot("notes-folders")
        tap("Projects")
        shot("folder")
        back()
        back()

        app.buttons["Tasks"].firstMatch.tap()
        p(1.2)
        shot("tasks")

        app.open(URL(string: "korenative://open?path=Projects/Project%20Atlas.md")!)
        p(1.8)
        shot("note")

        app.buttons["Daily"].firstMatch.tap()
        p(1.0)
        let width = app.frame.width
        app.buttons.matching(identifier: "Settings").allElementsBoundByIndex.first { $0.exists && $0.frame.minX >= 0 && $0.frame.minX < width }?.tap()
        p(1.2)
        shot("settings")
        tap("Sync")
        shot("settings-sync")
        back()
        tap("Appearance")
        shot("settings-appearance")
        back()
        back()

        app.buttons["Chat"].firstMatch.tap()
        p(1.5)
        shot("chat")
    }
}
