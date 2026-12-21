import XCTest

/// Readwise in Connected apps on the real app: Kore Cloud syncs it, so the
/// row only hands over the token and shows the sync. A Debug build started
/// with `-KoreReadwiseFixture off|importing|connected|unreachable` draws that state with
/// no Kore Cloud. Screenshots go to `$KORE_SHOTS/readwise-<tag>-<light|dark>.png`.
///
///     TEST_RUNNER_KORE_VAULT=<vault> TEST_RUNNER_KORE_SHOTS=<dir> TEST_RUNNER_KORE_SCHEME=light \
///       xcodebuild test -configuration Debug -only-testing:KoreNativeUITests/ReadwiseCloudFlowTests
final class ReadwiseCloudFlowTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func launch(fixture: String) {
        continueAfterFailure = true
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-KoreReadwiseFixture", fixture,
                               "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        p(1.2)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func staticText(containing text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/readwise-\(tag)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    /// Settings > Connected apps > Readwise; the row's value before it opens.
    @discardableResult private func openReadwise(_ tag: String) -> String {
        let width = app.frame.width
        app.buttons.matching(identifier: "Settings").allElementsBoundByIndex.first { $0.exists && $0.frame.minX >= 0 && $0.frame.minX < width }?.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let apps = app.buttons["Connected apps"].firstMatch
        for _ in 0..<5 where !(apps.exists && apps.isHittable) { app.swipeUp(); p(0.3) }
        apps.tap()
        XCTAssertTrue(app.navigationBars["Connected apps"].waitForExistence(timeout: 4))
        let row = app.buttons["connector-readwise"].firstMatch
        for _ in 0..<5 where !(row.exists && row.isHittable) { app.swipeUp(); p(0.3) }
        XCTAssertTrue(row.waitForExistence(timeout: 4), "the Readwise row")
        p(0.8)
        shot("row-\(tag)")
        let value = row.label
        row.tap()
        XCTAssertTrue(app.navigationBars["Readwise"].waitForExistence(timeout: 4))
        p(0.8)
        return value
    }

    func testConnectHandsTheTokenToKoreCloud() {
        launch(fixture: "off")
        XCTAssertTrue(openReadwise("off").contains("Not connected"))
        let token = app.secureTextFields["connector-token"]
        XCTAssertTrue(token.waitForExistence(timeout: 4), "the access token field")
        XCTAssertFalse(app.buttons["connector-connect"].isEnabled, "Connect waits for a token")
        XCTAssertTrue(app.buttons["Get access token"].exists)
        shot("sheet-off")
        // A refused token says so inline.
        token.tap()
        token.typeText("bad-token")
        app.buttons["connector-connect"].tap()
        XCTAssertTrue(app.staticTexts["Readwise rejected the access token"].waitForExistence(timeout: 5), "a refused token is reported")
        shot("sheet-refused")
        // A good one connects and the first import starts. A fresh sheet
        // starts with an empty field: a secure field can't be retyped reliably.
        app.closeSheet()
        app.buttons["connector-readwise"].firstMatch.tap()
        XCTAssertTrue(token.waitForExistence(timeout: 4))
        token.tap()
        token.typeText("good-token")
        app.buttons["connector-connect"].tap()
        XCTAssertTrue(app.buttons["readwise-sync-now"].waitForExistence(timeout: 5), "connected")
        XCTAssertTrue(app.staticTexts["Importing…"].exists, "the first import is under way")
        shot("sheet-just-connected")
    }

    /// Offline is not "Not connected": no token form for someone who is connected.
    func testUnreachableKoreCloudOffersARetry() {
        launch(fixture: "unreachable")
        XCTAssertTrue(openReadwise("unreachable").contains("Can’t check now"))
        XCTAssertTrue(app.buttons["cloud-source-retry"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.secureTextFields["connector-token"].exists, "it may well be connected")
        shot("sheet-unreachable")
    }

    func testImportingShowsItsProgress() {
        launch(fixture: "importing")
        XCTAssertTrue(openReadwise("importing").contains("Importing"))
        XCTAssertTrue(app.staticTexts["Importing… 42 notes"].waitForExistence(timeout: 4))
        shot("sheet-importing")
    }

    func testConnectedSyncsAndDisconnects() {
        launch(fixture: "connected")
        XCTAssertTrue(openReadwise("connected").contains("Every 15 minutes"))
        XCTAssertTrue(app.staticTexts["Every 15 minutes · Input/Readwise"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["318 notes · 12 updated"].exists)
        XCTAssertTrue(app.staticTexts["readwise-status"].label.contains("Last run"))
        shot("sheet-connected")
        // The settings block: a type of its own, saved when the field is done.
        let type = app.textFields["field-Type"]
        for _ in 0..<4 where !(type.exists && type.isHittable) { app.swipeUp(); p(0.3) }
        XCTAssertTrue(type.waitForExistence(timeout: 4), "the Type field")
        XCTAssertTrue(app.staticTexts["readwise-preview"].label.contains("Input/Readwise/Books/Atomic Habits.md"))
        type.replaceText("Highlight\n")
        p(0.6)
        XCTAssertTrue(staticText(containing: "Every note is a Highlight, its").waitForExistence(timeout: 3), "the type Kore Cloud kept")
        shot("sheet-settings")
        let bad = app.textFields["field-File name"]
        for _ in 0..<4 where !(bad.exists && bad.isHittable) { app.swipeDown(); p(0.3) }
        bad.replaceText("{isbn}\n")
        XCTAssertTrue(staticText(containing: "isn’t a Readwise field").waitForExistence(timeout: 3), "a bad pattern is refused before any call")
        shot("sheet-settings-refused")
        // A field chip adds to the file name; the preview follows.
        app.buttons["readwise-field-author"].tap()
        p(0.6)
        XCTAssertTrue(app.staticTexts["readwise-preview"].label.contains("Atomic Habits James Clear.md"), app.staticTexts["readwise-preview"].label)
        // A property off loses its key field; a section on joins the body.
        let cover = app.switches["readwise-property-cover"]
        for _ in 0..<6 where !(cover.exists && cover.isHittable) { app.swipeUp(); p(0.3) }
        XCTAssertTrue(app.textFields["readwise-property-cover-key"].exists, "the key of a property that is on")
        cover.tap()
        p(0.6)
        XCTAssertFalse(app.textFields["readwise-property-cover-key"].exists, "an off property has no key")
        let summary = app.switches["readwise-section-summary"]
        for _ in 0..<4 where !(summary.exists && summary.isHittable) { app.swipeUp(); p(0.3) }
        summary.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        p(0.6)
        XCTAssertEqual(summary.value as? String, "1", "the summary section is on")
        shot("sheet-shape")
        // Apply to the notes already written.
        let apply = app.buttons["readwise-apply"]
        app.reveal(apply)
        XCTAssertTrue(apply.label.contains("Apply to 318 notes"), apply.label)
        apply.tap()
        let result = app.staticTexts["readwise-apply-line"]
        app.reveal(result)
        XCTAssertTrue(result.label.contains("Last update: 318 notes"), "the result of Apply: \(result.label)")
        shot("sheet-applied")
        let disconnect = app.buttons["readwise-disconnect"]
        app.reveal(disconnect)
        disconnect.tap()
        p(0.6)
        shot("disconnect-confirm")
        // The dialog's own button, not the row's under it.
        app.buttons.matching(NSPredicate(format: "label == 'Disconnect' AND identifier != 'readwise-disconnect'")).firstMatch.tap()
        XCTAssertTrue(app.secureTextFields["connector-token"].waitForExistence(timeout: 4), "back to the token form")
        shot("sheet-disconnected")
    }
}
