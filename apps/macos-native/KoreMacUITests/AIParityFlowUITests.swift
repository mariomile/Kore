import XCTest

/// The AI features Tauri has and the Mac copied (report gap-native-2026-12-21,
/// H1-H7): Settings > AI in Kore lists Claude Code, Codex and Cursor with
/// their sign-in rows and offers ChatGPT by plan; Writing has the smooth
/// cursor switch; AI in Kore the own-MCP opt-in too; the chat's + menu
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
        for theme in ["light", "dark"] { checkSettings(theme) }
    }

    private func checkSettings(_ theme: String) {
        let app = launch(["-kore.mac.theme", theme])
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        menu(app, "Settings…")
        pane(app, "AI in Kore")

        XCTAssertTrue(text(app, "Claude Code").waitForExistence(timeout: 10), "Claude Code has its row")
        XCTAssertTrue(text(app, "Codex").exists, "Codex has its row")
        XCTAssertTrue(text(app, "Cursor").exists, "Cursor has its row")
        XCTAssertTrue(text(app, "cursor-agent login").exists || text(app, "It only reads your notes").exists,
                      "Cursor's row says how to get it, or that it answers read-only")
        shot(app, "settings-ai-engines-\(theme)")

        // ChatGPT pays with the plan: a sign-in button in place of a key.
        let add = button(app, "Add a provider")
        reveal(app, add)
        add.click()
        let provider = named(app, "Anthropic")
        XCTAssertTrue(provider.waitForExistence(timeout: 5), "the provider menu starts on Anthropic")
        // The model list above pushes it under the sheet's edge, where a click closes Settings.
        reveal(app, provider)
        pick(app, "ChatGPT", from: provider)
        let signIn = button(app, "Sign in with ChatGPT")
        XCTAssertTrue(signIn.waitForExistence(timeout: 5), "ChatGPT asks for a sign-in, not a key")
        reveal(app, signIn)
        shot(app, "settings-ai-chatgpt-\(theme)")
        button(app, "Cancel").click()

        let ownMcp = text(app, "Let Kore chat use your own MCP servers")
        XCTAssertTrue(ownMcp.waitForExistence(timeout: 10), "the own-MCP opt-in is there")
        reveal(app, ownMcp)
        shot(app, "settings-ai-own-mcp-\(theme)")

        pane(app, "Writing")
        let caret = text(app, "Smooth cursor")
        XCTAssertTrue(caret.waitForExistence(timeout: 5), "Writing has the smooth cursor switch")
        reveal(app, caret)
        shot(app, "settings-writing-caret-\(theme)")
        app.terminate()
    }

    func testAnUploadedFileRidesTheNextMessage() throws {
        let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("kore-e2e-brief.txt")
        try "Launch on Friday.".write(to: file, atomically: true, encoding: .utf8)

        for theme in ["light", "dark"] { checkUpload(file, theme) }
    }

    private func checkUpload(_ file: URL, _ theme: String) {
        let app = launch(["-KoreDemoChat", "YES", "-kore.mac.theme", theme])
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        menu(app, "Chat")
        let add = element(app, "chat.add")
        XCTAssertTrue(add.waitForExistence(timeout: 10), "the composer has its + menu")
        XCTAssertTrue(named(app, "Add files or notes to the chat").exists, "VoiceOver names it")
        pick(app, "Upload files", from: add)

        choose(app, file.path, button: "Open")

        let chip = text(app, file.lastPathComponent)
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "the file waits in the composer as a chip")
        shot(app, "chat-file-waiting-\(theme)")

        let field = element(app, "chat.composer")
        field.click()
        field.typeText("What does it say?\r")
        sleep(7)
        XCTAssertFalse(element(app, "chat.empty").exists, "the conversation replaced the empty page")
        XCTAssertTrue(text(app, file.lastPathComponent).exists, "the sent message shows its file")
        shot(app, "chat-file-sent-\(theme)")
        app.terminate()
    }
}
