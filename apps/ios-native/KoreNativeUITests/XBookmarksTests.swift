import XCTest

/// X in Kore Native: the Integrations row in both states (a Debug build
/// started with `-KoreXFixture off|connected`, no Kore Cloud needed), and an
/// X post the share sheet sent, as the app writes it into `Input/X` and
/// today's daily. Screenshots go to `$KORE_SHOTS/x-<tag>-<light|dark>.png`.
///
///     TEST_RUNNER_KORE_VAULT=<vault> TEST_RUNNER_KORE_SHOTS=<dir> TEST_RUNNER_KORE_SCHEME=light \
///       xcodebuild test -configuration Debug -only-testing:KoreNativeUITests/XBookmarksTests
final class XBookmarksTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }

    private func launch(fixture: String) {
        continueAfterFailure = true
        app.launchArguments = ["-KoreVaultPath", vault, "-KoreXFixture", fixture, "-list.openOnFolders", "NO",
                               "-editor.textSize", "17", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        p(1.2)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/x-\(tag)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    private func openConnectedApps() {
        let width = app.frame.width
        app.buttons.matching(identifier: "Settings").allElementsBoundByIndex.first { $0.exists && $0.frame.minX >= 0 && $0.frame.minX < width }?.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let row = app.buttons["Connected apps"].firstMatch
        for _ in 0..<5 where !(row.exists && row.isHittable) { app.swipeUp(); p(0.3) }
        row.tap()
        XCTAssertTrue(app.navigationBars["Connected apps"].waitForExistence(timeout: 4))
        p(0.8)
    }

    private func openX() {
        let row = app.buttons["connector-x"].firstMatch
        for _ in 0..<5 where !(row.exists && row.isHittable) { app.swipeUp(); p(0.3) }
        XCTAssertTrue(row.waitForExistence(timeout: 4), "the X row")
        shot(row.label.contains("@") ? "row-connected" : "row-off")
        row.tap()
        XCTAssertTrue(app.navigationBars["X"].waitForExistence(timeout: 4))
        p(0.8)
    }

    func testNotConnected() {
        launch(fixture: "off")
        openConnectedApps()
        openX()
        XCTAssertTrue(app.buttons["x-step-portal"].exists, "step 1 opens X's developer portal")
        XCTAssertTrue(app.textFields["x-client-id"].exists, "Client ID field")
        XCTAssertTrue(app.buttons["x-callback"].exists, "callback URL to copy")
        XCTAssertFalse(app.buttons["x-connect"].isEnabled, "Connect waits for a Client ID")
        shot("sheet-off")
        app.textFields["x-client-id"].tap()
        app.textFields["x-client-id"].typeText("Rk9vQmFyQ2xpZW50SWQ")
        XCTAssertTrue(app.buttons["x-connect"].isEnabled)
        shot("sheet-typed")
    }

    func testConnected() {
        launch(fixture: "connected")
        openConnectedApps()
        openX()
        XCTAssertTrue(app.staticTexts["@mariomiletta"].exists)
        XCTAssertTrue(app.buttons["x-sync-now"].exists && app.buttons["x-disconnect"].exists)
        shot("sheet-connected")
        // The same settings block as Readwise, with the daily link X writes.
        XCTAssertTrue(app.staticTexts["x-preview"].label.hasPrefix("Input/X/"), app.staticTexts["x-preview"].label)
        let daily = app.switches["x-daily"]
        for _ in 0..<8 where !(daily.exists && daily.isHittable) { app.swipeUp(); p(0.3) }
        XCTAssertEqual(daily.value as? String, "1", "new posts link in the daily note")
        XCTAssertTrue(app.textFields["field-Under"].exists, "under the Links heading")
        shot("sheet-settings")
        let disconnect = app.buttons["x-disconnect"]
        for _ in 0..<4 where !(disconnect.exists && disconnect.isHittable) { app.swipeUp(); p(0.3) }
        disconnect.tap()
        p(0.6)
        shot("disconnect-confirm")
    }

    /// Runs after the share sheet saved an X post: the app writes its note as it opens.
    func testSharedPostLands() throws {
        launch(fixture: "off")
        let folder = URL(fileURLWithPath: vault).appendingPathComponent("Input/X")
        var notes: [String] = []
        for _ in 0..<30 {
            notes = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".md") && $0 != "Old post.md" }
            if !notes.isEmpty { break }
            p(1)
        }
        let name = try XCTUnwrap(notes.first, "no X note was written")
        let text = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
        XCTAssertTrue(text.contains("tags:\n  - X\n"), text)
        XCTAssertTrue(text.contains("source: share"), text)
        XCTAssertTrue(text.contains("raccolta: AI"), text)
        XCTAssertTrue(text.contains("## Le mie note"), text)
        p(1.5)
        shot("daily-line")
        let title = (name as NSString).deletingPathExtension
        let link = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", String(title.prefix(12)))).firstMatch
        if link.waitForExistence(timeout: 4) {
            link.tap()
            p(1.5)
            shot("note")
        }
    }
}
