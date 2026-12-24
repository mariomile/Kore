import XCTest

/// The chats behind ☰ on the real app, over invented chats in a folder of
/// their own (`-KoreDemoChats`): the days, a search in the messages, the list
/// by keyboard alone, a new name for the open chat, and Undo after Delete.
final class ChatMenuFlowUITests: KoreFlowTestCase {
    private func open(theme: String) -> XCUIApplication {
        let app = launch(["-KoreDemoChat", "YES", "-KoreDemoChats", "YES", "-chat.name", "Ada", "-kore.mac.theme", theme])
        menu(app, "Chat")
        openList(app)
        return app
    }

    private func openList(_ app: XCUIApplication) {
        let chats = app.buttons["Chats"].firstMatch
        XCTAssertTrue(chats.waitForExistence(timeout: 15), "the chat's header")
        chats.click()
        XCTAssertTrue(element(app, "chatMenu.search").waitForExistence(timeout: 5), "the list opens")
    }

    private func row(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func says(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", words, words)).firstMatch
    }

    func testTheListSearchesMessagesByKeyboard() {
        for theme in ["light", "dark"] {
            let app = open(theme: theme)
            XCTAssertTrue(says(app, "Pinned").exists, "the pinned chats first")
            XCTAssertTrue(says(app, "Last 7 days").exists, "then the others by day")
            XCTAssertTrue(row(app, "Two things are left: the Offline tiles").exists, "the last answer under the title, without its marks")
            shot(app, "chat-menu-\(theme)")

            // The field has the keyboard: typing searches, Return opens the first match.
            app.typeText("legend")
            XCTAssertTrue(row(app, "Offline map launch").waitForNonExistence(timeout: 4), "only what was found stays")
            XCTAssertTrue(row(app, "the map legend with Ada").exists, "a search finds words inside a message")
            shot(app, "chat-menu-search-\(theme)")
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(element(app, "chatMenu.search").waitForNonExistence(timeout: 4), "the list closes")
            XCTAssertTrue(says(app, "eleven tasks done").waitForExistence(timeout: 4), "on the chat found")

            openList(app)
            app.typeText("passport")
            XCTAssertTrue(says(app, "No chats match “passport”").waitForExistence(timeout: 4))
            shot(app, "chat-menu-none-\(theme)")
            app.terminate()
        }
    }

    func testRenameTheOpenChatThenDeleteAndUndo() {
        let app = open(theme: "light")
        row(app, "Focaccia for twelve people").click()
        openList(app)
        // ⌥Return opens the menu of the row the arrows are on.
        app.typeText("Focaccia")
        XCTAssertTrue(row(app, "Offline map launch").waitForNonExistence(timeout: 4))
        app.typeKey(.return, modifierFlags: .option)
        let rename = app.menuItems["Rename"].firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 4), "the row's menu by keyboard")
        rename.click()
        XCTAssertTrue(element(app, "chatMenu.rename").waitForExistence(timeout: 4))
        app.typeText("Focaccia for a crowd\r")
        XCTAssertTrue(row(app, "Focaccia for a crowd").waitForExistence(timeout: 4), "the new name in the list")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value == 'Focaccia for a crowd'")).firstMatch.exists, "and over the open chat")

        row(app, "Focaccia for a crowd").rightClick()
        // The menu bar has a Delete of its own.
        let delete = app.menuItems.matching(identifier: "Delete").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(delete, "Delete in the chat's menu")
        delete?.click()
        XCTAssertTrue(row(app, "Focaccia for a crowd").waitForNonExistence(timeout: 4), "it leaves the list")
        let undo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Undo'")).firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 3), "Undo, while the chat can come back")
        shot(app, "chat-menu-deleted")
        app.typeKey(.escape, modifierFlags: [])
        undo.click()
        openList(app)
        XCTAssertTrue(row(app, "Focaccia for a crowd").waitForExistence(timeout: 4), "it is back, under its new name")
    }
}
