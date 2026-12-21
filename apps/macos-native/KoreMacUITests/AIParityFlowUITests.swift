import XCTest

/// The AI features Tauri has and the Mac copied (report gap-native-2026-12-21,
/// H1-H7): Settings > AI in Kore lists Claude Code, Codex and Cursor with
/// their sign-in rows and offers ChatGPT by plan; Writing has the smooth
/// caret switch; Connect Agents the own-MCP opt-in; the chat's + menu
/// uploads a file that rides the next message. CI has none of the CLIs and
/// no accounts, so every flow stops before a sign-in; the demo engine answers.
final class AIParityFlowUITests: KoreFlowTestCase {
    private func text(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", words, words)).firstMatch
    }

    private func button(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func pane(_ app: XCUIApplication, _ name: String) {
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@", name, name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Settings lists \(name)")
        row.click()
        sleep(1)
    }

    func testSettingsOfferEveryEngineChatGPTSmoothCaretAndOwnMcp() {
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        menu(app, "Settings…")
        pane(app, "AI in Kore")

        XCTAssertTrue(text(app, "Claude Code").waitForExistence(timeout: 10), "Claude Code has its row")
        XCTAssertTrue(text(app, "Codex").exists, "Codex has its row")
        XCTAssertTrue(text(app, "Cursor").exists, "Cursor has its row")
        XCTAssertTrue(text(app, "cursor-agent login").exists || text(app, "read-only").exists,
                      "Cursor's row says how to get it, or that it answers read-only")
        shot(app, "settings-ai-engines")

        // ChatGPT pays with the plan: a sign-in button in place of a key.
        button(app, "Add provider").click()
        let provider = app.menuButtons.matching(NSPredicate(format: "label CONTAINS 'Anthropic'")).firstMatch
        XCTAssertTrue(provider.waitForExistence(timeout: 5), "the provider menu starts on Anthropic")
        provider.click()
        let chatgpt = app.menuItems["ChatGPT"].firstMatch
        XCTAssertTrue(chatgpt.waitForExistence(timeout: 5), "ChatGPT is a provider on the Mac too")
        chatgpt.click()
        XCTAssertTrue(button(app, "Sign in with ChatGPT").waitForExistence(timeout: 5), "ChatGPT asks for a sign-in, not a key")
        shot(app, "settings-ai-chatgpt")
        button(app, "Cancel").click()

        pane(app, "Writing")
        let caret = text(app, "Smooth caret animation")
        XCTAssertTrue(caret.waitForExistence(timeout: 5), "Writing has the smooth caret switch")
        shot(app, "settings-writing-caret")

        pane(app, "Connect Agents")
        XCTAssertTrue(text(app, "Let Kore chat use your own MCP servers").waitForExistence(timeout: 10),
                      "Connect Agents offers the own-MCP opt-in")
        shot(app, "settings-agents-own-mcp")
    }

    func testAnUploadedFileRidesTheNextMessage() throws {
        let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("kore-e2e-brief.txt")
        try "Launch on Friday.".write(to: file, atomically: true, encoding: .utf8)

        let app = launch(["-KoreDemoChat", "YES"])
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        menu(app, "Chat")
        let add = element(app, "chat.add")
        XCTAssertTrue(add.waitForExistence(timeout: 10), "the composer has its + menu")
        add.click()
        XCTAssertTrue(app.menuItems["Mention a note @"].waitForExistence(timeout: 5), "+ mentions a note")
        let upload = app.menuItems["Upload files"].firstMatch
        XCTAssertTrue(upload.exists, "+ uploads files")
        shot(app, "chat-add-menu")
        upload.click()

        // The open panel: go to the file by its path.
        let panel = app.sheets.firstMatch.exists ? app.sheets.firstMatch : app.dialogs.firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 10), "Upload files opens the open panel")
        panel.typeKey("g", modifierFlags: [.command, .shift])
        sleep(1)
        app.typeText(file.path + "\r")
        sleep(1)
        app.typeKey(.return, modifierFlags: [])

        let chip = text(app, "kore-e2e-brief.txt")
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "the file waits in the composer as a chip")
        shot(app, "chat-file-waiting")

        let field = element(app, "chat.composer")
        field.click()
        field.typeText("What does it say?\r")
        sleep(4)
        XCTAssertFalse(element(app, "chat.empty").exists, "the conversation replaced the empty page")
        XCTAssertTrue(text(app, "kore-e2e-brief.txt").exists, "the sent message shows its file")
        shot(app, "chat-file-sent")
    }
}
