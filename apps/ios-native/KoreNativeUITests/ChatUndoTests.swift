import XCTest

/// Chat edits land directly, one Undo away (Kore #860): the demo tools set a
/// property on Books/Dune.md, the line under the reply offers Undo, and Undo
/// puts the note back as it was. It writes that note itself.
///
///     TEST_RUNNER_KORE_VAULT=<synthetic vault> TEST_RUNNER_KORE_SHOTS=<dir> TEST_RUNNER_KORE_SCHEME=light \
///       xcodebuild test -only-testing:KoreNativeUITests/ChatUndoTests …
final class ChatUndoTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vaultPath: String { env["KORE_VAULT"] ?? "/nonexistent" }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        Thread.sleep(forTimeInterval: 0.6)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/v24-chat-\(tag)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    private func dune() -> String { (try? String(contentsOfFile: "\(vaultPath)/Books/Dune.md", encoding: .utf8)) ?? "" }

    func testUndoAChatEdit() throws {
        continueAfterFailure = false
        let before = "---\ntype: book\nstatus: reading\n---\n# Dune\n\nThe first of the series.\n"
        try FileManager.default.createDirectory(atPath: "\(vaultPath)/Books", withIntermediateDirectories: true)
        try before.write(toFile: "\(vaultPath)/Books/Dune.md", atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", vaultPath, "-KoreDemoTools", "YES", "-chat.name", "Mario", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 25))
        app.buttons["Chat"].firstMatch.tap()
        // Any question runs the demo tools; a suggestion sends one.
        let ask = app.buttons["Summarize my week"]
        XCTAssertTrue(ask.waitForExistence(timeout: 10))
        ask.tap()
        let status = app.buttons["chat.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10), "one line says what the AI does now")
        shot("status")
        let undo = app.buttons["chat-undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 25), "the change line offers Undo")
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(dune().contains("status: done"), "the edit landed by itself")
        XCTAssertTrue(status.label.hasPrefix("Worked"), "the line ends on what it did")
        XCTAssertEqual(status.value as? String, "Collapsed")
        shot("undo")
        status.tap()
        XCTAssertTrue(app.descendants(matching: .any)["chat.steps"].waitForExistence(timeout: 5), "a tap opens the steps")
        shot("steps")
        status.tap()
        // The line with Undo is the answer's last, under the composer until read on.
        let latest = app.buttons["chat-scroll-to-end"].firstMatch
        XCTAssertTrue(latest.waitForExistence(timeout: 5), "the answer goes on under the composer")
        latest.tap()
        Thread.sleep(forTimeInterval: 1.2)
        undo.tap()
        XCTAssertTrue(app.staticTexts["Undone"].waitForExistence(timeout: 10))
        XCTAssertEqual(dune(), before, "Undo put the note back")
        shot("undone")
    }
}
