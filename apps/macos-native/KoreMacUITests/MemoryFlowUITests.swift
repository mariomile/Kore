import AppKit
import XCTest

/// Memory (Tauri's memory-screen.tsx) on the real app: Import memories and
/// Agent instructions open the copyable prompts, Open USER.md opens the file.
final class MemoryFlowUITests: KoreFlowTestCase {
    func testMemoryOffersThePromptsAndTheIdentityFiles() {
        // CI seeds AGENTS.md with `cyber_brain:` and System/identity/USER.md (macos-native-proto.yml).
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        app.typeKey("o", modifierFlags: .command)
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 10), "Quick Open shows")
        app.typeText(">Memory")
        sleep(1)
        app.typeKey(.return, modifierFlags: [])

        let importButton = app.buttons["Import memories"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 15), "the vault's memory shows its header actions")
        importButton.click()
        XCTAssertTrue(app.staticTexts["Import memories from another AI"].waitForExistence(timeout: 10), "the import prompt opens")
        let copy = element(app, "memory.copyPrompt")
        copy.click()
        XCTAssertTrue(app.buttons["Copied"].waitForExistence(timeout: 5), "the prompt is copied")
        let pasted = NSPasteboard.general.string(forType: .string) ?? ""
        XCTAssertTrue(pasted.contains("vault_guide"), "the clipboard holds the import prompt")
        shot(app, "memory-import")

        app.buttons["Custom instructions"].click()
        XCTAssertTrue(app.staticTexts["Agent custom instructions"].waitForExistence(timeout: 5), "the instructions tab shows")
        XCTAssertTrue(app.staticTexts["ChatGPT: Settings → Personalization → Custom instructions."].exists, "ChatGPT says where they go")
        app.buttons["Claude / Cursor / Grok"].click()
        XCTAssertTrue(app.staticTexts["Claude: Profile → Settings → Account → Instructions for Claude."].waitForExistence(timeout: 5), "Claude says where they go")
        app.buttons["Done"].click()

        let user = app.buttons["Open USER.md"]
        XCTAssertTrue(user.waitForExistence(timeout: 10), "the overview links USER.md")
        XCTAssertFalse(app.buttons["Open SOUL.md"].exists, "no SOUL.md in this vault, so no link")
        user.click()
        let editor = app.textViews.firstMatch
        let opened = NSPredicate(format: "value CONTAINS 'Who the user is.'")
        wait(for: [expectation(for: opened, evaluatedWith: editor)], timeout: 10)
    }
}
