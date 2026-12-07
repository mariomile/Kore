import XCTest

/// The chat's empty state and steering (bench/screenshots/v21-chat-*): the
/// suggestions and saved prompts, the "All notes" context label, and a typed
/// message that redirects a streaming reply. The demo engine answers, so no
/// provider or network is needed.
final class ChatTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = true
        let prompts = #"[{"id":"p1","label":"Draft a follow-up email","body":"Draft a follow-up email to ","mode":"append"},{"id":"p2","label":"Fix grammar","body":"Fix the grammar of {{selected_text}}","mode":"replace"}]"#
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-KoreDemoChat", "YES", "-chat.name", "Mario",
                               "-ai.prompts", "<" + prompts.utf8.map { String(format: "%02x", $0) }.joined() + ">"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        Thread.sleep(forTimeInterval: 1.2)
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    func testEmptyStateAndSteering() {
        app.buttons["Chat"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.5)
        if app.keyboards.firstMatch.exists { app.buttons.matching(NSPredicate(format: "label == 'Summarize my week'")).firstMatch.tap() }
        XCTAssertTrue(app.buttons["Summarize my week"].waitForExistence(timeout: 4), "the suggestions list")
        XCTAssertTrue(app.otherElements["Context: all notes in \(URL(fileURLWithPath: env["KORE_VAULT"] ?? "").lastPathComponent)"].exists
                      || app.staticTexts["All notes"].exists, "the context label")
        shot("v21-chat-empty")
        app.buttons["Summarize my week"].tap()
        Thread.sleep(forTimeInterval: 0.6)
        // The composer's field, under the reply.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 150, dy: 759)).tap()
        Thread.sleep(forTimeInterval: 0.8)
        app.typeText("Only the tasks")
        shot("v21-chat-steering")
        XCTAssertTrue(app.buttons["Steer"].exists || !app.buttons["Stop"].exists, "the button steers while a reply streams")
        // The demo reply may already be done; then the same button sends.
        if app.buttons["Steer"].exists { app.buttons["Steer"].tap() } else { app.buttons["Send"].firstMatch.tap() }
        Thread.sleep(forTimeInterval: 3)
        shot("v21-chat-steered")
        XCTAssertTrue(app.staticTexts["Only the tasks"].exists, "the steering message joined the conversation")
    }
}
