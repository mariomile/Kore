import XCTest

/// The chats list on the real app, over invented chats in a folder of their
/// own (`-KoreDemoChats`): the days, a search in the messages, a new name for
/// the open chat, Undo after Delete, and the ways back to the chat.
final class ChatMenuUITests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = true
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-KoreDemoChat", "YES", "-KoreDemoChats", "YES",
                               "-chat.name", "Ada", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        XCTAssertTrue(app.buttons["Chat"].firstMatch.waitForExistence(timeout: 25))
        app.buttons["Chat"].firstMatch.tap()
        XCTAssertTrue(chats.waitForExistence(timeout: 10), "the chat's header")
        chats.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the list opens")
    }

    private var chats: XCUIElement { app.buttons["Chats"].firstMatch }
    private var title: XCUIElement { app.staticTexts["Chats"].firstMatch }

    /// In the list: the open chat's header carries its title too.
    private func row(_ words: String) -> XCUIElement {
        app.scrollViews.buttons.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func pick(_ action: String, on words: String) {
        row(words).press(forDuration: 0.8)
        let button = app.buttons[action].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 4), "\(action) in the chat's menu")
        button.tap()
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        Thread.sleep(forTimeInterval: 0.6)
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    func testTheListSearchesMessagesAndOpensAChat() {
        XCTAssertTrue(app.staticTexts["Pinned"].exists, "the pinned chats first")
        XCTAssertTrue(app.staticTexts["Today"].exists, "then the others by day")
        XCTAssertTrue(row("Two things are left: the Offline tiles").exists, "the last answer under the title, without its marks")
        shot("chat-menu")

        app.textFields["Search"].firstMatch.tap()
        app.typeText("legend")
        XCTAssertTrue(row("Offline map launch").waitForNonExistence(timeout: 4), "only what was found stays")
        XCTAssertTrue(row("the map legend with Ada").exists, "a search finds words inside a message")
        shot("chat-menu-search")
        row("Summarize my week").tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 4), "the chat comes back")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'eleven tasks done'")).firstMatch.waitForExistence(timeout: 4),
                      "with its answer")
        shot("chat-menu-opened")

        chats.tap()
        app.textFields["Search"].firstMatch.tap()
        app.typeText("passport")
        XCTAssertTrue(app.staticTexts["No chats match “passport”"].waitForExistence(timeout: 4))
        shot("chat-menu-none")
    }

    func testRenameTheOpenChatThenDeleteAndUndo() {
        row("Focaccia for twelve people").tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 4))
        chats.tap()
        pick("Rename", on: "Focaccia for twelve people")
        let field = app.alerts["Rename chat"].textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        field.tap()
        field.typeText(" and two more")
        app.alerts.buttons["Rename"].tap()
        XCTAssertTrue(row("and two more").waitForExistence(timeout: 4), "the new name in the list")

        pick("Delete", on: "and two more")
        XCTAssertTrue(app.buttons["Undo"].firstMatch.waitForExistence(timeout: 3), "Undo, while the chat can come back")
        shot("chat-menu-deleted")
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(row("and two more").waitForExistence(timeout: 4), "it is back, under its new name")
    }

    func testATapOrASwipeBringsTheChatBack() {
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 4), "a tap on the chat closes the list")
        let left = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.45))
        let right = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.45))
        left.press(forDuration: 0.05, thenDragTo: right)
        XCTAssertTrue(title.waitForExistence(timeout: 4), "a swipe right opens it")
        right.press(forDuration: 0.05, thenDragTo: left)
        XCTAssertTrue(title.waitForNonExistence(timeout: 4), "a swipe left closes it")
        XCTAssertTrue(app.buttons["Summarize my week"].firstMatch.exists, "on the chat it left, not on the row the swipe crossed")
    }
}
