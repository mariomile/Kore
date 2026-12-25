import AppKit
import XCTest

/// Memory (Tauri's memory-screen.tsx) on the real app: the ••• menu
/// opens the two prompts to copy, and Who you are opens USER.md.
final class MemoryFlowUITests: KoreFlowTestCase {
    func testMemoryOffersThePromptsAndTheIdentityFiles() {
        // The CI vault has a cyber-brain AGENTS.md (seed-types.py) and System/identity/USER.md (macos-native-proto.yml).
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        menu(app, "Memory")

        let more = element(app, "memory.more")
        XCTAssertTrue(more.waitForExistence(timeout: 15), "the vault's memory shows its menu")
        shot(app, "memory-page")
        func pick(_ title: String) {
            more.click()
            let item = app.menuItems[title].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "the menu offers \(title)")
            item.click()
        }
        pick("Import memories…")
        XCTAssertTrue(app.staticTexts["Import memories"].waitForExistence(timeout: 10), "the import prompt opens")
        let copy = element(app, "memory.copyPrompt")
        copy.click()
        XCTAssertTrue(app.buttons["Copied"].waitForExistence(timeout: 5), "the prompt is copied")
        let pasted = NSPasteboard.general.string(forType: .string) ?? ""
        XCTAssertTrue(pasted.contains("vault_guide"), "the clipboard holds the import prompt")
        shot(app, "memory-import")

        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(copy.waitForNonExistence(timeout: 5), "Esc closes it")

        pick("Agent instructions…")
        XCTAssertTrue(app.staticTexts["ChatGPT: Settings, Personalization, Custom instructions."].waitForExistence(timeout: 5), "ChatGPT says where they go")
        app.buttons["Claude, Cursor, Grok"].click()
        XCTAssertTrue(app.staticTexts["Claude: Settings, Account, Instructions for Claude."].waitForExistence(timeout: 5), "Claude says where they go")
        shot(app, "memory-instructions")
        app.typeKey(.escape, modifierFlags: [])

        let overview = app.buttons["Overview"].firstMatch
        XCTAssertTrue(overview.waitForExistence(timeout: 5), "Overview is offered")
        overview.click()

        let user = app.buttons["Who you are"]
        XCTAssertTrue(user.waitForExistence(timeout: 10), "the overview links USER.md")
        shot(app, "memory-overview")
        XCTAssertFalse(app.buttons["How agents behave"].exists, "no SOUL.md in this vault, so no link")
        user.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let editor = app.textViews.firstMatch
        let opened = NSPredicate(format: "value CONTAINS 'Who the user is.'")
        wait(for: [expectation(for: opened, evaluatedWith: editor)], timeout: 10)
    }
}
