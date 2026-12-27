import XCTest

/// Drives Settings, Sync against the local stand-in for GitHub
/// (bench/sync/mock-remote.py). Needs the mock running and a Debug build, as
/// ci/flows.sh gives it:
///
///     python3 bench/sync/mock-remote.py 8777 --seed
///     KORE_VAULT=<synthetic vault> KORE_SHOTS=<dir> KORE_GITHUB=http://127.0.0.1:8777 xcodebuild test … \
///       -only-testing:KoreNativeUITests/SyncTests
///
/// Never point KORE_VAULT at a real vault: the sync writes and deletes there.
final class SyncTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var suffix: String { env["KORE_SCHEME"] ?? "light" }
    private var github: String { env["KORE_GITHUB"] ?? "http://127.0.0.1:8777" }

    override func setUp() { continueAfterFailure = true }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/v20-sync-\(tag)-\(suffix).png"))
    }

    private func wait(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func launch() {
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent",
                               "-KoreGitHubAPI", github,
                               "-list.openOnFolders", "NO", "-editor.textSize", "17"]
        XCUIDevice.shared.appearance = suffix == "dark" ? .dark : .light
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        wait(1.5)
    }

    private func openSync() {
        let width = app.frame.width
        let settings = app.buttons.matching(identifier: "Settings").allElementsBoundByIndex.first { $0.exists && $0.frame.minX >= 0 && $0.frame.minX < width }
        settings?.tap()
        wait(1)
        shot("0-settings")
        let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sync'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5), "Sync row")
        // Whatever else says "Sync" (a status pill) is skipped: take the row that opens the page.
        for row in rows.allElementsBoundByIndex where row.isHittable {
            row.tap()
            if app.navigationBars["Sync"].waitForExistence(timeout: 3) { break }
        }
        XCTAssertTrue(app.navigationBars["Sync"].exists)
        wait(1)
    }

    /// The page as it opens on a Release build, nothing connected: no mock needed.
    func testSyncPageOpens() {
        launch()
        openSync()
        XCTAssertTrue(app.staticTexts["Sync with"].firstMatch.exists || app.buttons["GitHub"].firstMatch.exists, "the services show")
        shot("page")
    }

    /// A run starts unconnected, whatever an earlier run left in the Keychain.
    private func disconnectIfNeeded() {
        app.swipeUp()
        let disconnect = app.buttons["Disconnect GitHub"].firstMatch
        if disconnect.waitForExistence(timeout: 2) {
            disconnect.tap()
            app.buttons["Disconnect"].firstMatch.tap()
            wait(1)
        }
    }

    private func call(_ path: String) {
        let done = expectation(description: path)
        URLSession.shared.dataTask(with: URL(string: github + path)!) { _, _, _ in done.fulfill() }.resume()
        wait(for: [done], timeout: 5)
    }

    private func headline(is text: String, timeout: Double = 40) {
        let headline = app.staticTexts["sync-headline"]
        XCTAssertTrue(headline.waitForExistence(timeout: 20))
        expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: headline)
        waitForExpectations(timeout: timeout)
    }

    /// Connects `mario-test/notes` with a pasted token and waits for the first sync.
    private func connect(shots: Bool) {
        app.buttons["sync-with-github"].firstMatch.tap()
        let existing = app.buttons["Use an existing repository"]
        XCTAssertTrue(existing.waitForExistence(timeout: 5))
        existing.tap()
        let field = app.textFields["repo-existing"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("mario-test/notes")
        if shots { shot("2-repo") }
        app.buttons["Continue"].tap()
        let token = app.buttons["Use a personal access token instead"]
        // A credential an earlier run left in the Keychain signs in by itself.
        if token.waitForExistence(timeout: 8) {
            if shots { shot("3-signin") }
            token.tap()
            let secure = app.secureTextFields["github-token"]
            XCTAssertTrue(secure.waitForExistence(timeout: 3))
            secure.tap()
            secure.typeText("ghp_mocktoken")
            if shots { shot("4-token") }
            app.buttons["Save token"].tap()
        } else {
            shot("3-no-signin-step")
        }
        XCTAssertTrue(app.navigationBars["Sync"].waitForExistence(timeout: 20))
        headline(is: "Everything is in sync")
        wait(1)
    }

    func testConnectSyncDisconnect() throws {
        launch()
        openSync()
        disconnectIfNeeded()
        shot("1-off")
        connect(shots: true)
        shot("5-synced")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "mario-test/notes")).firstMatch.exists)

        app.swipeUp()
        wait(1)
        shot("6-github")

        app.buttons["Disconnect GitHub"].firstMatch.tap()
        wait(0.5)
        shot("7-confirm")
        app.buttons["Disconnect"].firstMatch.tap()
        wait(1.5)
        headline(is: "Sync is off", timeout: 10)
        shot("8-disconnected")
    }

    /// Another device deletes nearly everything: Kore stops, nothing is lost,
    /// and "Delete them anyway" carries it out.
    func testPausedDeletions() throws {
        launch()
        openSync()
        disconnectIfNeeded()
        connect(shots: false)
        call("/__wipe")
        app.buttons["Sync now"].firstMatch.tap()
        headline(is: "Sync is paused")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'files would be deleted'")).firstMatch.exists, "how many files wait for a yes")
        shot("9-paused")
        app.buttons["Delete them anyway"].firstMatch.tap()
        wait(0.5)
        shot("11-delete-confirm")
        app.buttons["Delete"].firstMatch.tap()
        headline(is: "Everything is in sync")
        shot("12-after-delete")
    }
}
