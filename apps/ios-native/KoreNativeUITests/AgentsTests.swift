import XCTest

/// Settings' search and Connected apps, driven on a synthetic vault with
/// recorded connector replies (bench/connector-fixtures). Screenshots go to
/// `$KORE_SHOTS/v20-agents-<tag>-<light|dark>.png`; set the simulator's
/// appearance before the run.
///
///     TEST_RUNNER_KORE_VAULT=<vault> TEST_RUNNER_KORE_FIXTURES=<bench/connector-fixtures> TEST_RUNNER_KORE_SHOTS=<dir> TEST_RUNNER_KORE_SCHEME=light \
///       xcodebuild test-without-building -only-testing:KoreNativeUITests/AgentsTests
///
/// Never point KORE_VAULT at a real vault: the connectors write notes into it.
final class AgentsTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }

    override func setUp() {
        continueAfterFailure = true
        app.launchArguments = ["-KoreVaultPath", vault, "-KoreConnectorFixtures", env["KORE_FIXTURES"] ?? "/nonexistent",
                               "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        p(1.2)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/v20-agents-\(tag)-\(scheme).png"))
    }

    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: "\(vault)/\(path)") }

    private func text(_ path: String) -> String { (try? String(contentsOfFile: "\(vault)/\(path)", encoding: .utf8)) ?? "" }

    /// Taps a row, scrolling the list when it is below the fold.
    private func tapRow(_ label: String) {
        // A row is a button; a section header with the same words is only text.
        let button = app.buttons[label].firstMatch
        let row = button.exists ? button : app.staticTexts[label].firstMatch
        for _ in 0..<5 where !(row.exists && row.isHittable) { app.swipeUp(); p(0.3) }
        XCTAssertTrue(row.waitForExistence(timeout: 4), "row \(label)")
        waitUntilStill(row)
        row.tap()
        p(0.9)
    }

    /// A list that still scrolls takes the tap as a stop, not as a press.
    private func waitUntilStill(_ element: XCUIElement) {
        var last = CGRect.null
        for _ in 0..<20 where element.frame != last { last = element.frame; p(0.2) }
    }

    /// Closes the top sheet and waits until it has left: on a slow Mac a
    /// tap at the page under it lands on the sheet that is still leaving.
    private func closeConnector() {
        let closes = app.buttons.matching(identifier: "Close")
        let open = closes.count
        closes.lastMatch.tap()
        for _ in 0..<50 where closes.count >= open { p(0.2) }
        XCTAssertTrue(app.buttons["connector-granola"].wait(for: \.isHittable, toEqual: true, timeout: 10), "the sheet has left")
    }

    private func flip(_ label: String) {
        app.switches[label].firstMatch.flipSwitch()
        p(0.4)
    }

    private func openSettings() {
        app.openSettings()
        p(0.8)
    }

    /// Search opens from the header's button and finds Memory by its words.
    func testSettingsSearchFindsMemory() {
        openSettings()
        app.buttons["settings-search"].firstMatch.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 4), "the button opens the search field")
        search.tap()
        search.typeText("memory")
        XCTAssertTrue(app.staticTexts["What your AIs go by"].firstMatch.waitForExistence(timeout: 3), "search finds Memory")
        shot("search")
    }

    // MARK: Connected apps

    func testConnectedApps() {
        openSettings()
        tapRow("Connected apps")
        XCTAssertTrue(app.navigationBars["Connected apps"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Granola"].waitForExistence(timeout: 10) && app.staticTexts["Readwise"].exists)
        XCTAssertTrue(app.switches["Show today's meetings"].waitForExistence(timeout: 10), "calendar switch")
        shot("connected")

        // Granola: a rejected key says so, a good one connects and syncs.
        app.buttons["connector-granola"].tap()
        let token = app.secureTextFields["connector-token"]
        XCTAssertTrue(token.waitForExistence(timeout: 10))
        shot("granola-connect")
        token.tap()
        token.typeText("bad-token")
        app.buttons["connector-connect"].tap()
        XCTAssertTrue(app.staticTexts["Granola: the access token was rejected"].waitForExistence(timeout: 10), "a rejected key is reported")
        shot("granola-rejected")
        // A fresh sheet: the good key, with past items imported.
        closeConnector()
        app.buttons["connector-granola"].tap()
        XCTAssertTrue(token.waitForExistence(timeout: 10))
        app.switches["connector-import"].flipSwitch()
        token.tap()
        token.typeText("good-key")
        app.buttons["connector-connect"].tap()
        let status = app.staticTexts["connector-status"]
        XCTAssertTrue(app.switches["connector-sync"].waitForExistence(timeout: 15), "connected")
        let done = NSPredicate(format: "label CONTAINS 'new note'")
        expectation(for: done, evaluatedWith: status)
        waitForExpectations(timeout: 30)
        p(0.6)
        shot("granola-connected")
        XCTAssertTrue(exists("Granola/2026-11-17 Weekly sync.md"), "the meeting note is in the vault")
        XCTAssertTrue(exists("Granola/2026-11-18 Kickoff Atlas Q1.md"))
        XCTAssertFalse(text("Granola/2026-11-17 Weekly sync.md").contains("## Transcript"), "transcript is off by default")
        XCTAssertTrue(text(".kore.json").contains("granola"), "settings saved in the vault")

        app.swipeUp()
        p(0.4)
        shot("granola-connected-more")

        // Turn the transcript and the daily link on: they show in the settings file.
        flip("Transcript")
        flip("Link in daily note")
        p(0.6)
        let saved = text(".kore.json")
        XCTAssertTrue(saved.contains("\"transcript\": true") && saved.contains("\"dailyLink\": true"), "content and daily link saved: \(saved)")
        shot("granola-options")
        app.swipeDown()
        closeConnector()
        XCTAssertTrue(app.staticTexts["Every 15 minutes"].waitForExistence(timeout: 10), "the row shows the frequency")
        shot("connected-after")
    }
}

private extension XCUIElementQuery {
    var lastMatch: XCUIElement { allElementsBoundByIndex.last ?? element(boundBy: 0) }
}
