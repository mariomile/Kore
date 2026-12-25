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
        app.buttons.matching(NSPredicate(format: "label IN {'Steer', 'Send'}")).firstMatch.tap()
        Thread.sleep(forTimeInterval: 3)
        shot("v21-chat-steered")
        XCTAssertTrue(app.staticTexts["Only the tasks"].exists, "the steering message joined the conversation")
        XCTAssertTrue(app.buttons["Send"].firstMatch.waitForExistence(timeout: 30), "the reply ends")
        Thread.sleep(forTimeInterval: 1)
        let ends = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Get Friday'")).allElementsBoundByIndex
        let reply = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'Reply…'")).firstMatch
        shot("chat-steered-end")
        XCTAssertLessThanOrEqual(ends.last?.frame.maxY ?? .infinity, reply.frame.minY, "the page followed the reply to its last line")
        let save = app.buttons.matching(NSPredicate(format: "label == 'Save reply as note'")).allElementsBoundByIndex
        XCTAssertLessThanOrEqual(save.last?.frame.maxY ?? .infinity, reply.frame.minY - 12, "the reply's buttons stand clear of the composer")
    }

    /// The answer goes on while the user is in another app: back in Kore it is
    /// already whole. The simulator only has iOS's short time; the longer one
    /// needs a real iPhone.
    func testTheAnswerGoesOnInAnotherApp() {
        app.buttons["Chat"].firstMatch.tap()
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'Ask your notes anything…'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the composer")
        field.tap()
        app.typeText("Plan my day, slowly")
        app.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Stop"].firstMatch.waitForExistence(timeout: 5), "the answer is on its way")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 24)
        app.activate()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Get Friday'")).firstMatch.waitForExistence(timeout: 2), "the whole answer is there")
        XCTAssertFalse(app.buttons["Stop"].firstMatch.exists, "nothing was left to wait for")
        shot("chat-back-from-another-app")
    }

    /// Typing on a new chat: the header stays below the status bar, the
    /// composer above the keys, and the suggestions between them.
    func testTheKeyboardLeavesTheHeaderAndTheComposerInSight() {
        app.buttons["Chat"].firstMatch.tap()
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'Ask your notes anything…'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the composer")
        field.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 6), "the keyboard is up")
        Thread.sleep(forTimeInterval: 1)
        shot("chat-keyboard-new")
        let close = app.buttons["Close"].firstMatch.frame, add = app.buttons["Add"].firstMatch.frame
        XCTAssertGreaterThan(close.minY, 50, "the header is below the status bar")
        XCTAssertLessThanOrEqual(add.maxY, keyboard.frame.minY, "the composer's buttons are above the keys")
        // Without a provider the page starts with the row that adds one.
        let provider = app.buttons["Add an AI provider"].firstMatch
        let first = (provider.exists ? provider : app.buttons["Summarize my week"].firstMatch).frame
        XCTAssertGreaterThanOrEqual(first.minY, close.maxY, "the suggestions start below the header")
        XCTAssertLessThan(first.maxY, field.frame.minY, "the suggestions end above the composer")
    }
}
