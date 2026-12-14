import XCTest

/// Every Settings page, in order, as a screenshot: `$KORE_SHOTS/v22-settings-<page>-<light|dark>.png`.
/// Set the simulator's appearance before the run, and never point KORE_VAULT at a real vault.
///
///     TEST_RUNNER_KORE_VAULT=<vault> TEST_RUNNER_KORE_SHOTS=<dir> TEST_RUNNER_KORE_SCHEME=light \
///       xcodebuild test-without-building -only-testing:KoreNativeUITests/SettingsShotsTests
final class SettingsShotsTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = true
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        p(1.2)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/v22-settings-\(tag)-\(scheme).png"))
    }

    private func tapRow(_ label: String) {
        let button = app.buttons[label].firstMatch
        let row = button.exists ? button : app.staticTexts[label].firstMatch
        for _ in 0..<5 where !(row.exists && row.isHittable) { app.swipeUp(); p(0.3) }
        XCTAssertTrue(row.waitForExistence(timeout: 4), "row \(label)")
        row.tap()
        p(1.0)
    }

    private func back() {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        p(0.7)
    }

    func testEveryPage() {
        let width = app.frame.width
        app.buttons.matching(identifier: "Settings").allElementsBoundByIndex.first { $0.exists && $0.frame.minX >= 0 && $0.frame.minX < width }?.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        p(1.0)
        shot("home")
        for (title, tag) in [("Sync", "sync"), ("AI in Kore", "ai"), ("Connect Agents", "agents"), ("Connected apps", "connected"),
                             ("Appearance", "appearance"), ("Writing", "writing"), ("About Kore", "about")] {
            tapRow(title)
            shot(tag)
            app.swipeUp(); p(0.6)
            shot("\(tag)-2")
            back()
        }
        // The vault card is the way into the Vault page.
        app.buttons["vault-card"].firstMatch.tap()
        p(1.0)
        shot("vault")
        app.swipeUp(); p(0.6)
        shot("vault-2")
    }
}
