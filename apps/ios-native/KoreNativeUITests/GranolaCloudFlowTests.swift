import XCTest

/// Granola on Kore Cloud in Connected apps: with Kore Cloud the row opens
/// Kore Cloud's sheet (key, then the shared settings block), and this
/// iPhone's own Granola connector stops. A Debug build started with
/// `-KoreGranolaCloudFixture off|checking|connected` draws that state with no Kore
/// Cloud. Screenshots go to `$KORE_SHOTS/granola-cloud-<tag>-<light|dark>.png`.
final class GranolaCloudFlowTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func launch(fixture: String) {
        continueAfterFailure = true
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-KoreGranolaCloudFixture", fixture,
                               "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        p(1.2)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/granola-cloud-\(tag)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    private func openGranola() -> String {
        let width = app.frame.width
        app.buttons.matching(identifier: "Settings").allElementsBoundByIndex.first { $0.exists && $0.frame.minX >= 0 && $0.frame.minX < width }?.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let apps = app.buttons["Connected apps"].firstMatch
        for _ in 0..<5 where !(apps.exists && apps.isHittable) { app.swipeUp(); p(0.3) }
        apps.tap()
        XCTAssertTrue(app.navigationBars["Connected apps"].waitForExistence(timeout: 4))
        let row = app.buttons["connector-granola"].firstMatch
        for _ in 0..<5 where !(row.exists && row.isHittable) { app.swipeUp(); p(0.3) }
        XCTAssertTrue(row.waitForExistence(timeout: 4), "the Granola row")
        p(0.8)
        let value = row.label
        row.tap()
        XCTAssertTrue(app.navigationBars["Granola"].waitForExistence(timeout: 4))
        p(0.8)
        return value
    }

    func testConnectHandsTheKeyToKoreCloud() {
        launch(fixture: "off")
        XCTAssertTrue(openGranola().contains("Not connected"))
        let token = app.secureTextFields["connector-token"]
        XCTAssertTrue(token.waitForExistence(timeout: 4), "the API key field")
        XCTAssertFalse(app.buttons["connector-import"].exists, "Kore Cloud reads the past itself: no device import switch")
        shot("sheet-off")
        token.tap()
        token.typeText("bad-token")
        app.buttons["connector-connect"].tap()
        XCTAssertTrue(app.staticTexts["Granola rejected the API key"].waitForExistence(timeout: 5), "a refused key is reported")
        // A fresh sheet starts with an empty field: a secure field can't be retyped reliably.
        app.closeSheet()
        app.buttons["connector-granola"].firstMatch.tap()
        XCTAssertTrue(token.waitForExistence(timeout: 4))
        token.tap()
        token.typeText("good-token")
        app.buttons["connector-connect"].tap()
        XCTAssertTrue(app.buttons["granola-sync-now"].waitForExistence(timeout: 5), "connected")
        shot("sheet-just-connected")
    }

    func testTheFirstPassSaysItChecksPastMeetings() {
        launch(fixture: "checking")
        XCTAssertTrue(openGranola().contains("Checking…"))
        XCTAssertTrue(app.staticTexts["64 meetings in your vault, 4 new"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["granola-status"].label.hasPrefix("Kore Cloud is checking past meetings"), app.staticTexts["granola-status"].label)
        shot("sheet-checking")
    }

    func testConnectedShowsTheSettingsBlock() {
        launch(fixture: "connected")
        XCTAssertTrue(openGranola().contains("Every 15 minutes"))
        XCTAssertTrue(app.staticTexts["86 meetings in your vault"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["granola-preview"].label.contains("Granola/2026-11-17 Weekly sync.md"), app.staticTexts["granola-preview"].label)
        shot("sheet-connected")
        let transcript = app.switches["granola-section-transcript"]
        for _ in 0..<6 where !(transcript.exists && transcript.isHittable) { app.swipeUp(); p(0.3) }
        XCTAssertEqual(transcript.value as? String, "0", "the transcript is off by default")
        shot("sheet-body")
        let daily = app.switches["granola-daily"]
        for _ in 0..<4 where !(daily.exists && daily.isHittable) { app.swipeUp(); p(0.3) }
        XCTAssertTrue(daily.exists, "Granola links meetings in the daily note")
        let apply = app.buttons["granola-apply"]
        for _ in 0..<4 where !(apply.exists && apply.isHittable) { app.swipeUp(); p(0.3) }
        XCTAssertTrue(apply.label.contains("Apply to 86 notes"), apply.label)
        shot("sheet-apply")
    }
}
