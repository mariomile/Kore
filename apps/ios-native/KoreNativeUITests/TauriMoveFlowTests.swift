import XCTest

/// "Bring in your old Kore" as a person meets it: a fresh app finds what the
/// old one left (TauriMoveSeed), brings it in, and has it after a relaunch.
/// Run in light and dark (`TEST_RUNNER_KORE_SCHEME`), seeded before each.
final class TauriMoveFlowTests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func shot(_ name: String) {
        guard let folder = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(folder)/move-\(name)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    func testAFreshAppBringsInTheOldOne() throws {
        continueAfterFailure = false
        app.launch()
        XCTAssertTrue(app.staticTexts["Bring in your old Kore"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 1)
        shot("offer")

        app.buttons["old-kore-action"].tap()
        XCTAssertTrue(app.staticTexts["It’s all here"].waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 1)
        shot("done")
        app.buttons["old-kore-action"].tap()
        XCTAssertTrue(app.staticTexts["It’s all here"].waitForNonExistence(timeout: 5))

        // A new launch: nothing on offer any more, and the private note opens.
        app.terminate()
        app.launchArguments = ["-KoreStartURL", "korenative://open?path=notes/Diary.md"]
        app.launch()
        let diary = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Only on this iPhone.'")).firstMatch
        XCTAssertTrue(diary.waitForExistence(timeout: 15), "the private note opens with its words")
        XCTAssertFalse(app.staticTexts["Bring in your old Kore"].exists)
        Thread.sleep(forTimeInterval: 1)
        shot("note")

        // The chat is in Chat's history.
        app.terminate()
        app.launchArguments = ["-KoreStartURL", "korenative://chat"]
        app.launch()
        XCTAssertTrue(app.buttons["Chats"].waitForExistence(timeout: 15))
        app.buttons["Chats"].tap()
        let plans = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Plans'")).firstMatch
        XCTAssertTrue(plans.waitForExistence(timeout: 5))
        plans.tap()
        let reply = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Ship it.' OR value CONTAINS 'Ship it.'")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        shot("chat")
    }
}
