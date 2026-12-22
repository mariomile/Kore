import XCTest

/// Settings, Agents (with Memory) and Connected apps, driven on a synthetic
/// vault (bench/make-page-vault.py, then bench/add-memory.py) with recorded
/// connector replies (bench/connector-fixtures). Screenshots go to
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
        row.tap()
        p(0.9)
    }

    /// A switch in a list row: the row is one element, the switch inside it takes the tap.
    private func flip(_ label: String) {
        let row = app.switches[label].firstMatch
        let inner = row.switches.firstMatch
        (inner.exists ? inner : row).tap()
        p(0.4)
    }

    private func back() {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        p(0.7)
    }

    private func openSettings() {
        let width = app.frame.width
        let button = app.buttons.matching(identifier: "Settings").allElementsBoundByIndex.first { $0.exists && $0.frame.minX >= 0 && $0.frame.minX < width }
        button?.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        p(0.8)
    }

    // MARK: Agents and Memory

    func testAgentsAndMemory() {
        openSettings()
        // Search finds the new rows by their words.
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("memory")
        p(0.8)
        XCTAssertTrue(app.staticTexts["What they know about you"].firstMatch.exists, "search finds Memory")
        shot("search")
        search.buttons["Clear text"].tap()
        p(0.6)

        tapRow("Connect Agents")
        XCTAssertTrue(app.navigationBars["Connect Agents"].waitForExistence(timeout: 4))
        for name in ["Claude", "ChatGPT", "Grok"] { XCTAssertTrue(app.staticTexts[name].exists, name) }
        shot("agents")

        tapRow("Memory")
        XCTAssertTrue(app.navigationBars["Memory"].waitForExistence(timeout: 4))
        p(1.2)
        shot("memory-episodes")
        XCTAssertTrue(app.staticTexts["Atlas brief"].exists, "the written episode is listed")

        app.staticTexts["Atlas brief"].firstMatch.tap()
        p(1.2)
        XCTAssertTrue(app.staticTexts["What it learned"].waitForExistence(timeout: 4))
        shot("episode")
        app.swipeUp()
        p(0.6)
        shot("episode-changes")
        back()

        // The session no episode covers is put together from the runs.
        app.swipeUp()
        p(0.4)
        shot("memory-episodes-more")
        app.swipeDown()

        app.segmentedControls.firstMatch.buttons.element(boundBy: 1).tap()
        p(1)
        XCTAssertTrue(app.staticTexts["Send Grace the Atlas plan before the review"].waitForExistence(timeout: 4), "open loops")
        shot("memory-overview")
        app.swipeUp()
        p(0.5)
        shot("memory-overview-more")
    }

    // MARK: Connected apps

    func testConnectedApps() {
        openSettings()
        tapRow("Connected apps")
        XCTAssertTrue(app.navigationBars["Connected apps"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["Granola"].exists && app.staticTexts["Readwise"].exists)
        XCTAssertTrue(app.switches["Show today's meetings"].exists, "calendar switch")
        shot("connected")

        // Granola: a rejected key says so, a good one connects and syncs.
        app.buttons["connector-granola"].tap()
        let token = app.secureTextFields["connector-token"]
        XCTAssertTrue(token.waitForExistence(timeout: 4))
        shot("granola-connect")
        token.tap()
        token.typeText("bad-token")
        app.buttons["connector-connect"].tap()
        XCTAssertTrue(app.staticTexts["Granola: the access token was rejected"].waitForExistence(timeout: 10), "a rejected key is reported")
        shot("granola-rejected")
        // A fresh sheet: the good key, with past items imported.
        app.buttons.matching(identifier: "Close").lastMatch.tap()
        p(1)
        app.buttons["connector-granola"].tap()
        XCTAssertTrue(token.waitForExistence(timeout: 6))
        app.switches["connector-import"].switches.firstMatch.tap()
        token.tap()
        token.typeText("good-key")
        app.buttons["connector-connect"].tap()
        let status = app.staticTexts["connector-status"]
        XCTAssertTrue(app.switches["connector-sync"].waitForExistence(timeout: 8), "connected")
        let done = NSPredicate(format: "label CONTAINS 'new note'")
        expectation(for: done, evaluatedWith: status)
        waitForExpectations(timeout: 15)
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
        app.buttons.matching(identifier: "Close").lastMatch.tap()
        p(1)
        XCTAssertTrue(app.staticTexts["Every 15 minutes"].waitForExistence(timeout: 3), "the row shows the frequency")
        shot("connected-after")

        // Readwise.
        app.buttons["connector-readwise"].tap()
        XCTAssertTrue(app.secureTextFields["connector-token"].waitForExistence(timeout: 4))
        shot("readwise-connect")
        app.secureTextFields["connector-token"].tap()
        app.secureTextFields["connector-token"].typeText("good-token")
        app.buttons["connector-connect"].tap()
        XCTAssertTrue(app.switches["connector-sync"].waitForExistence(timeout: 8))
        expectation(for: NSPredicate(format: "label CONTAINS 'new note'"), evaluatedWith: app.staticTexts["connector-status"])
        waitForExpectations(timeout: 15)
        p(0.6)
        shot("readwise-connected")
        XCTAssertTrue(exists("Readwise/Atomic Habits.md") && exists("Readwise/The Bitter Lesson.md"), "highlights notes in the vault")

        // Sync again: nothing new.
        app.buttons["connector-sync-now"].tap()
        expectation(for: NSPredicate(format: "label == 'Up to date'"), evaluatedWith: app.staticTexts["connector-status"])
        waitForExpectations(timeout: 15)
        shot("readwise-uptodate")

        // Disconnect.
        app.swipeUp()
        p(0.4)
        app.buttons["connector-disconnect"].tap()
        p(0.6)
        shot("readwise-disconnect")
        app.buttons.matching(identifier: "Disconnect").lastMatch.tap()
        XCTAssertTrue(app.secureTextFields["connector-token"].waitForExistence(timeout: 4), "back to the connect form")
        XCTAssertTrue(exists("Readwise/Atomic Habits.md"), "notes stay after disconnect")
        shot("readwise-disconnected")
    }
}

private extension XCUIElementQuery {
    var lastMatch: XCUIElement { allElementsBoundByIndex.last ?? element(boundBy: 0) }
}
