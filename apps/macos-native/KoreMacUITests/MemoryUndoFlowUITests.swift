import XCTest

/// Episode Undo (Tauri's memory-episodes.tsx): the episode's Undo asks
/// first, then runs the vault's own memory script with Node and says how it
/// went. The CI vault carries the kit's scripts (macos-native-proto.yml).
final class MemoryUndoFlowUITests: KoreFlowTestCase {
    func testUndoAsksThenRunsTheVaultsMemoryScript() {
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        menu(app, "Memory")
        let undo = element(app, "memory.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 15), "an episode the kit wrote offers Undo")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Open note'")).firstMatch.exists, "and opens its note")
        undo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()

        let ask = app.staticTexts["Undo this episode?"].firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 5), "Undo asks first")
        shot(app, "memory-undo-ask")
        app.buttons["Cancel"].firstMatch.click()
        XCTAssertTrue(ask.waitForNonExistence(timeout: 5), "Cancel leaves the episode as it is")

        undo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        // The alert's own Undo, not the episode's pill of the same name.
        let confirm = app.sheets.buttons["Undo"].firstMatch
        if confirm.exists { confirm.click() } else { app.dialogs.buttons["Undo"].firstMatch.click() }
        let answer = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Episode undone' OR label BEGINSWITH 'Couldn’t undo the episode'")).firstMatch
        let answered = answer.waitForExistence(timeout: 30)
        shot(app, "memory-undo-done")
        if answered { print("[e2e] undo answer: \(answer.label)") }
        XCTAssertTrue(answered, "the kit ran and Kore says how it went")
        XCTAssertFalse(answer.label.contains("needs Node.js"), "Node was found")
        XCTAssertFalse(answer.label.contains("no memory script"), "the script was found")
    }
}
