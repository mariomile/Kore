import XCTest

/// Fields that open ready to type: keys go to the window, as a person's do,
/// so each flow fails if the field did not take the keyboard (the table's
/// new row did not, 2026-12-19: SwiftUI focus on appear is dropped inside a
/// kept page).
final class TypingFlowUITests: KoreFlowTestCase {
    private func open(_ app: XCUIApplication, nav icon: String) {
        let button = element(app, "sidebar.nav.\(icon)")
        XCTAssertTrue(button.waitForExistence(timeout: 30), "the sidebar has \(icon)")
        button.click()
    }

    /// Tasks > + : type a task and Return; it lands in today's daily and shows.
    func testANewTaskIsTypedAtOnce() {
        let app = launch()
        open(app, nav: "Checklist")
        let add = element(app, "tasks.new")
        XCTAssertTrue(add.waitForExistence(timeout: 15), "Tasks has its + button")
        add.click()
        XCTAssertTrue(app.textFields["New task"].firstMatch.waitForExistence(timeout: 5), "the quick-add line opens")
        sleep(1)
        app.typeText("Flow test task\r")
        XCTAssertTrue(app.staticTexts["Flow test task"].firstMatch.waitForExistence(timeout: 15), "the typed task shows in Tasks")
        shot(app, "tasks-new")
    }

    /// Chat: the composer has the keyboard as the page opens.
    func testTheChatComposerTakesTheKeyboard() {
        // A demo chat: these words, never sent, are not kept for the next flow.
        let app = launch(["-KoreDemoChat", "YES"])
        open(app, nav: "Chat")
        let composer = element(app, "chat.composer")
        XCTAssertTrue(composer.waitForExistence(timeout: 15), "Chat shows its composer")
        sleep(1)
        app.typeText("Flow test words")
        shot(app, "chat-typed")
        let value = composer.value as? String ?? ""
        print("[e2e] chat composer value: \(value)")
        XCTAssertTrue(value.contains("Flow test words"), "the typed words land in the composer")
    }
}
