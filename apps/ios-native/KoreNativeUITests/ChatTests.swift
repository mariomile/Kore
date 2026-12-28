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
        // On Daily the chat would be about the day.
        app.buttons["Tasks"].firstMatch.tap()
        app.buttons["Chat"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.5)
        if app.keyboards.firstMatch.exists { app.buttons.matching(NSPredicate(format: "label == 'Summarize my week'")).firstMatch.tap() }
        XCTAssertTrue(app.buttons["Summarize my week"].waitForExistence(timeout: 4), "the suggestions list")
        XCTAssertTrue(app.otherElements["Context: all notes in \(URL(fileURLWithPath: env["KORE_VAULT"] ?? "").lastPathComponent)"].exists
                      || app.staticTexts["All notes"].exists, "the context label")
        shot("v21-chat-empty")
        app.buttons["Summarize my week"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Get Friday'")).firstMatch.waitForExistence(timeout: 20), "the suggestion is answered")
        XCTAssertTrue(app.buttons["Send"].firstMatch.waitForExistence(timeout: 10), "the first reply ends")
        // The composer's field, under the reply. "Slowly" keeps the demo reply going.
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'Reply…'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the composer")
        field.tap()
        app.typeText("Plan my day, slowly")
        app.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Stop"].firstMatch.waitForExistence(timeout: 5), "the reply is on its way")
        field.tap()
        app.typeText("Only the tasks")
        shot("v21-chat-steering")
        XCTAssertTrue(app.buttons["Steer"].firstMatch.waitForExistence(timeout: 3), "the button steers while a reply streams")
        app.buttons["Steer"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 3)
        shot("v21-chat-steered")
        XCTAssertTrue(app.staticTexts["Only the tasks"].exists, "the steering message joined the conversation")
        XCTAssertTrue(app.buttons["Send"].firstMatch.waitForExistence(timeout: 30), "the reply ends")
        Thread.sleep(forTimeInterval: 1)
        let reply = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'Reply…'")).firstMatch
        shot("chat-steered-end")
        let asked = app.staticTexts["Only the tasks"].frame, close = app.buttons["Close"].firstMatch.frame
        XCTAssertGreaterThanOrEqual(asked.minY, close.maxY - 8, "the question is below the header")
        XCTAssertLessThan(asked.minY, close.maxY + 90, "the question went to the top and stayed there")
        // An answer longer than the page is read on by hand, or with ↓.
        let latest = app.buttons["chat-scroll-to-end"].firstMatch
        if latest.exists { latest.tap(); Thread.sleep(forTimeInterval: 1.2) }
        XCTAssertFalse(latest.exists, "nothing further down")
        let ends = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Get Friday'")).allElementsBoundByIndex
        XCTAssertLessThanOrEqual(ends.last?.frame.maxY ?? .infinity, reply.frame.minY, "↓ shows the last line")
        let save = app.buttons.matching(NSPredicate(format: "label == 'Save reply as note'")).allElementsBoundByIndex
        XCTAssertLessThanOrEqual(save.last?.frame.maxY ?? .infinity, reply.frame.minY - 12, "the reply's buttons stand clear of the composer")
    }

    /// Words not sent are there when Chat opens again: in a new chat, and in
    /// one with an answer.
    func testWordsNotSentAreThereAgain() {
        app.buttons["Tasks"].firstMatch.tap()
        let field = app.descendants(matching: .any)["chat-composer"].firstMatch
        func reopen() {
            app.buttons["Close"].firstMatch.tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the chat closes")
            app.buttons["Chat"].firstMatch.tap()
            XCTAssertTrue(field.waitForExistence(timeout: 5), "the chat opens")
        }
        app.buttons["Chat"].firstMatch.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the composer")
        field.tap()
        app.typeText("Plan my")
        reopen()
        XCTAssertEqual(field.value as? String, "Plan my")
        field.tap()
        app.typeText(" day")
        XCTAssertEqual(field.value as? String, "Plan my day", "typing goes on after the kept words")
        app.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Get Friday'")).firstMatch.waitForExistence(timeout: 20), "the answer")
        field.tap()
        app.typeText("And after")
        reopen()
        XCTAssertEqual(field.value as? String, "And after")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Get Friday'")).firstMatch.exists, "in the same chat")
        shot("chat-words-kept")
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
        // iOS takes the keys away with the app and brings them back a moment
        // after it: the composer ends on them, never over an empty gap.
        Thread.sleep(forTimeInterval: 2)
        let keys = app.keyboards.firstMatch
        let floor = keys.exists ? keys.frame.minY : app.frame.maxY
        let gap = floor - app.buttons["chat-model"].firstMatch.frame.maxY
        XCTAssertTrue((0..<90).contains(gap), "the composer stands on the keyboard or at the bottom: \(gap)")
        if keys.exists {
            XCTAssertTrue(app.buttons["chat-scroll-to-end"].firstMatch.exists, "↓ for the text the composer hides")
        }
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
