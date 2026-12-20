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
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(ask.waitForNonExistence(timeout: 5), "Esc cancels and leaves the episode as it is")

        undo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        // The alert's own Undo, not the episode's pill of the same name.
        let undos = app.buttons.matching(NSPredicate(format: "label == 'Undo'")).allElementsBoundByIndex
        let confirm = undos.first { $0.identifier != "memory.undo" && $0.frame.minY > undo.frame.maxY }
        XCTAssertNotNil(confirm, "the alert has its Undo")
        confirm?.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        // The answer stays under the episode; an undone episode leaves the
        // list, and then the notice says it.
        let answer = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == 'memory.undo.result' OR label BEGINSWITH 'Episode undone'")).firstMatch
        let answered = answer.waitForExistence(timeout: 45)
        shot(app, "memory-undo-done")
        let said = (answer.value as? String) ?? answer.label
        print("[e2e] undo answer: \(said)")
        XCTAssertTrue(answered, "the kit ran and Kore says how it went")
        XCTAssertFalse(said.contains("needs Node.js"), "Node was found")
        XCTAssertFalse(said.contains("no memory script"), "the script was found")
    }
}
