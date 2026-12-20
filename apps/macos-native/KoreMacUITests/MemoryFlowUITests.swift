import AppKit
import XCTest

/// Memory (Tauri's memory-screen.tsx) on the real app: Import memories and
/// Agent instructions open the copyable prompts, Open USER.md opens the file.
final class MemoryFlowUITests: KoreFlowTestCase {
    func testMemoryOffersThePromptsAndTheIdentityFiles() {
        // The CI vault has a cyber-brain AGENTS.md (seed-types.py) and System/identity/USER.md (macos-native-proto.yml).
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        menu(app, "Memory")

        // A narrow window folds the header into its ••• (AdaptiveToolbar).
        let importButton = app.buttons["Import memories"].firstMatch
        if !importButton.waitForExistence(timeout: 8) {
            let more = app.buttons["Memory options"].firstMatch
            if more.waitForExistence(timeout: 5) { more.click() }
        }
        let shown = importButton.waitForExistence(timeout: 10)
        shot(app, "memory-page")
        XCTAssertTrue(shown, "the vault's memory shows its header actions")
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

        // The identity links head the Overview.
        var overview = app.buttons["Overview"].firstMatch
        if !overview.waitForExistence(timeout: 3) {
            app.buttons["Memory options"].firstMatch.click()
            overview = app.buttons["Overview"].firstMatch
        }
        XCTAssertTrue(overview.waitForExistence(timeout: 5), "Overview is offered")
        overview.click()
        // The folded header's popover stays open over the page: close it.
        if app.buttons["Memory options"].firstMatch.exists { app.typeKey(.escape, modifierFlags: []) }

        let user = app.buttons["Open USER.md"]
        XCTAssertTrue(user.waitForExistence(timeout: 10), "the overview links USER.md")
        XCTAssertFalse(app.buttons["Open SOUL.md"].exists, "no SOUL.md in this vault, so no link")
        user.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let editor = app.textViews.firstMatch
        let opened = NSPredicate(format: "value CONTAINS 'Who the user is.'")
        wait(for: [expectation(for: opened, evaluatedWith: editor)], timeout: 10)
    }
}
