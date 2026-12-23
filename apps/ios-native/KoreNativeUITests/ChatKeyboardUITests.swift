import XCTest

/// Typing in the chat on the real app: the header stays below the status bar
/// and the composer above the keys, ↓ keeps away from a chat already at its
/// end, and a tap, a scroll or a pull on the composer lowers the keyboard.
final class ChatKeyboardUITests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var keyboard: XCUIElement { app.keyboards.firstMatch }

    override func setUp() {
        continueAfterFailure = true
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-KoreDemoChat", "YES",
                               "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 25)
        Thread.sleep(forTimeInterval: 1.2)
        app.buttons["Chat"].firstMatch.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the composer")
    }

    private var field: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue IN %@", ["Ask your notes anything…", "Reply…"])).firstMatch
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        Thread.sleep(forTimeInterval: 0.6)
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    private func type() {
        field.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 6), "the keyboard is up")
        Thread.sleep(forTimeInterval: 0.6)
    }

    private func pageFits(_ when: String) {
        XCTAssertGreaterThan(app.buttons["Close"].firstMatch.frame.minY, 50, "\(when): the header is below the status bar")
        XCTAssertLessThanOrEqual(app.buttons["Add"].firstMatch.frame.maxY, keyboard.frame.minY, "\(when): the composer's buttons are above the keys")
    }

    private func drag(from start: CGVector, by distance: CGFloat) {
        let origin = app.coordinate(withNormalizedOffset: .zero).withOffset(start)
        origin.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 0, dy: distance)))
    }

    func testTypingKeepsThePageInPlaceAndTheKeyboardGoes() {
        type()
        pageFits("a new chat")
        shot("chat-keyboard-new")

        // Pulled down from the composer's own row.
        let row = app.buttons["Add"].firstMatch.frame
        drag(from: CGVector(dx: app.frame.midX, dy: row.midY), by: 160)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 4), "a pull on the composer's row lowers the keyboard")
        XCTAssertTrue(field.waitForExistence(timeout: 2), "and Chat stays open")
        type()
        drag(from: CGVector(dx: field.frame.midX, dy: field.frame.midY), by: 200)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 4), "a pull on the text field lowers the keyboard")
        XCTAssertTrue(field.waitForExistence(timeout: 2), "and Chat stays open")

        type()
        app.typeText("What is open today?")
        app.buttons["Send"].firstMatch.tap()
        if !keyboard.exists { type() }
        let latest = app.buttons["chat-scroll-to-end"].firstMatch
        XCTAssertFalse(latest.exists, "a short chat has nothing further down")
        shot("chat-keyboard-thinking")
        XCTAssertTrue(app.buttons["Send"].firstMatch.waitForExistence(timeout: 20), "the reply ends")
        Thread.sleep(forTimeInterval: 1)
        pageFits("a chat with a reply")
        XCTAssertFalse(latest.exists, "still at the end")
        shot("chat-keyboard-reply")

        // The empty strip beside the text, away from links and buttons.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 6, dy: 220)).tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 4), "a tap on the page lowers the keyboard")

        type()
        drag(from: CGVector(dx: app.frame.midX, dy: 200), by: 120)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 4), "a scroll lowers the keyboard")
        shot("chat-keyboard-gone")
    }

    /// A table in an answer is a table that fits the phone or scrolls.
    func testAnAnswersTableIsATable() {
        type()
        app.typeText("Show a table of my types")
        app.buttons["Send"].firstMatch.tap()
        func said(_ words: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        }
        let table = app.descendants(matching: .any).matching(identifier: "chat.table").firstMatch
        XCTAssertTrue(table.waitForExistence(timeout: 20), "the table")
        // Watched while it arrives: the pipes never show as words.
        let end = said("That's all of them."), raw = said("| Type"), limit = Date().addingTimeInterval(30)
        while !end.exists, Date() < limit { XCTAssertFalse(raw.exists, "no raw table while it arrives") }
        XCTAssertTrue(end.exists, "the answer ends")
        XCTAssertFalse(said("|---").exists, "no raw table")
        XCTAssertFalse(said("first.Here").exists, "a paragraph after the step")
        shot("chat-table")
    }
}
