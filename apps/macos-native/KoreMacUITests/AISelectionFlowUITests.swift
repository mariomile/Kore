import XCTest

/// The selection's AI menu (⌘⇧J): a prompt answers in a card under the
/// selection, and the arrow beside Retry runs it again on another model of
/// the chat's menu. The demo engine answers, so nothing leaves the runner.
final class AISelectionFlowUITests: KoreFlowTestCase {
    func testRetryWithAnotherModel() {
        for theme in ["light", "dark"] { checkRetry(theme) }
    }

    private func checkRetry(_ theme: String) {
        let app = launch(["-KoreDemoChat", "YES", "-kore.mac.theme", theme])
        quickOpen(app, "Project Atlas")
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "the note opens")
        sleep(1)
        editor.click()
        editor.typeKey(.upArrow, modifierFlags: .command)
        editor.typeKey(.rightArrow, modifierFlags: [.command, .shift])
        let before = editor.value as? String
        editor.typeKey("j", modifierFlags: [.command, .shift])
        let prompt = app.menuItems["Fix spelling and grammar"].firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 10), "the prompts")
        prompt.click()

        let replace = app.buttons["Replace"].firstMatch
        XCTAssertTrue(replace.waitForExistence(timeout: 10), "the card")
        expectReady(replace)
        shot(app, "ai-retry-answer-\(theme)")

        let retry = element(app, "ai-retry-model")
        XCTAssertTrue(retry.waitForExistence(timeout: 5), "the arrow beside Retry")
        // Whichever is the default here, the other one is picked.
        let other = named(app, "Retry with another model, now Sonnet 5.6").exists ? "Opus 5.6" : "Sonnet 5.6"
        pick(app, other, from: retry)
        XCTAssertTrue(named(app, "Retry with another model, now \(other)").waitForExistence(timeout: 5), "the picked model answers")
        expectReady(replace)
        shot(app, "ai-retry-other-model-\(theme)")

        app.buttons["Discard"].firstMatch.click()
        XCTAssertTrue(replace.waitForNonExistence(timeout: 5), "the card closes")
        XCTAssertEqual(editor.value as? String, before, "the note is untouched")
        app.terminate()
    }

    /// Replace lights up when the answer is complete.
    private func expectReady(_ replace: XCUIElement) {
        let ready = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: replace)
        wait(for: [ready], timeout: 40)
    }
}
