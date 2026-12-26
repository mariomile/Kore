import XCTest

/// Undoing a session (Tauri's memory-episodes.tsx): Undo asks
/// first, then runs the vault's own memory script, once allowed, and says how
/// it went. The CI vault carries the kit's scripts (macos-native-proto.yml).
final class MemoryUndoFlowUITests: KoreFlowTestCase {
    func testUndoAsksThenRunsTheVaultsMemoryScript() {
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        allowMemoryScript(app)
        menu(app, "Memory")
        let undo = element(app, "memory.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 15), "a session the kit wrote offers Undo")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Open its note'")).firstMatch.exists, "and opens its note")
        undo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()

        let ask = named(app, "Undo this session?")
        XCTAssertTrue(ask.waitForExistence(timeout: 5), "Undo asks first")
        shot(app, "memory-undo-ask")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(ask.waitForNonExistence(timeout: 5), "Esc cancels and leaves the session as it is")

        undo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        let confirm = app.buttons["Undo session"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the dialog names what it does")
        confirm.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        // The answer stays under the session's title; an undone session leaves the
        // list, and then the notice says it.
        let answer = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == 'memory.undo.result' OR label BEGINSWITH 'Undone.'")).firstMatch
        let answered = answer.waitForExistence(timeout: 45)
        shot(app, "memory-undo-done")
        let said = (answer.value as? String) ?? answer.label
        print("[e2e] undo answer: \(said)")
        XCTAssertTrue(answered, "the kit ran and Kore says how it went")
        for refusal in ["Node.js", "new on this Mac", "build of Kore has none"] {
            XCTAssertFalse(said.contains(refusal), "the script ran")
        }
    }
}
