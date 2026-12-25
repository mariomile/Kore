import XCTest

/// Room around an X post's card (Mario 2026-12-20: "Perché non posso mettere
/// uno spazio tra questi blocchi? In particolare prima del post x", on the
/// iPhone and the Mac): Return at the card's end starts the next item under
/// it, and an empty line made above the card stays once the caret leaves it
/// (EditorCore/BlockGaps, Tauri's K blank lines = 1 break + K-1 empty lines).
final class GapFlowUITests: KoreBlockFlowTestCase {
    func testEmptyLinesAroundAnXCard() {
        let app = launch()
        quickOpen(app, "Gaps sample")
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "the note opens")
        sleep(1)
        var text: String { (editor.value as? String) ?? "" }
        shot(app, "gaps-before")

        // The card is the note's last block and a closed one: a click on the
        // page under it makes a line there.
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).click()
        editor.typeText("Next link")
        sleep(1)
        XCTAssertTrue(text.hasSuffix("cares.\n\nNext link"), "a line under the post, not one of its quote: \(text.debugDescription)")
        shot(app, "gaps-after-card")
        let saved = waitForFile("Next link") { $0.contains("cares.\n\nNext link") }
        XCTAssertTrue(saved.contains("cares.\n\nNext link"), "and on disk: \(saved.debugDescription)")

        // The bullet above the card: Return, then Return on the empty item.
        editor.typeKey(.upArrow, modifierFlags: .command)
        editor.typeKey(.downArrow, modifierFlags: [])
        editor.typeKey(.rightArrow, modifierFlags: .command)
        editor.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(text.contains("[[X posts]]\n- \n- **Sahil"), "Return makes the next item: \(text.debugDescription)")
        editor.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(text.contains("[[X posts]]\n\n\n- **Sahil"), "the break and an empty line that shows: \(text.debugDescription)")
        // The caret leaves: the empty line stays.
        editor.typeKey(.downArrow, modifierFlags: .command)
        sleep(1)
        XCTAssertTrue(text.contains("[[X posts]]\n\n\n- **Sahil"), "the empty line is kept: \(text.debugDescription)")
        shot(app, "gaps-space-before-card")
    }

    /// Out of a list and a line further down: a word typed there stays there,
    /// and so does the caret once it is deleted. The places are read off the
    /// pictures; NotePageStackTests measures them.
    func testAWordAfterAnEmptyLineStaysThere() {
        let app = launch()
        quickOpen(app, "Gaps steps")
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "the note opens")
        sleep(1)
        var text: String { (editor.value as? String) ?? "" }
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).click()
        let start = Date()
        func tell(_ step: String) {
            print("[e2e] gaps \(step), \(String(format: "%.2f", -start.timeIntervalSinceNow)) s after the first key, on disk: \((file(holding: "# Gaps steps") ?? "").suffix(20).debugDescription)")
        }
        editor.typeText("- Harbour")
        for _ in 1...3 { editor.typeKey(.return, modifierFlags: []) }
        XCTAssertTrue(text.hasSuffix("- Harbour\n\n\n"), "out of the list and a line further: \(text.debugDescription)")
        shot(app, "gaps-steps-1-empty-line")
        tell("1-empty-line")
        editor.typeText("Tide")
        XCTAssertTrue(text.hasSuffix("- Harbour\n\n\nTide"), "the word is on the caret's line: \(text.debugDescription)")
        shot(app, "gaps-steps-2-word")
        tell("2-word")
        for _ in 1...4 { editor.typeKey(.delete, modifierFlags: []) }
        XCTAssertTrue(text.hasSuffix("- Harbour\n\n\n"), "deleted, the lines are as before: \(text.debugDescription)")
        shot(app, "gaps-steps-3-deleted")
        tell("3-deleted")
        let saved = waitForFile("- Harbour") { $0.hasSuffix("- Harbour\n\n\n") }
        XCTAssertTrue(saved.hasSuffix("- Harbour\n\n\n"), "and on disk: \(saved.debugDescription)")

        // The same line in the dark look, opened again from the file.
        app.terminate()
        let dark = launch(["-kore.mac.theme", "dark"])
        quickOpen(dark, "Gaps steps")
        let page = dark.textViews.firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 15), "the note opens in the dark look")
        sleep(1)
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).click()
        page.typeText("Tide")
        XCTAssertTrue((page.value as? String ?? "").hasSuffix("- Harbour\n\n\nTide"), "the word is on the empty line again")
        shot(dark, "gaps-steps-4-dark-word")
        for _ in 1...4 { page.typeKey(.delete, modifierFlags: []) }
        shot(dark, "gaps-steps-5-dark-deleted")
    }

    /// Words typed right under a task get an empty line over them. Undo with
    /// real key presses takes that line back with the first letter: no empty
    /// line is left behind, and Redo gives both back.
    func testUndoTakesTheLineOverTheWordsToo() {
        let app = launch()
        quickOpen(app, "Undoflow")
        let editor = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Undoflow task")).firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "the note opens")
        sleep(1)
        var text: String { (editor.value as? String) ?? "" }
        let before = text
        XCTAssertTrue(before.hasSuffix("task\n"), "the note ends on the line under the task: \(before.debugDescription)")
        editor.click()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("Tide")
        XCTAssertEqual(text, before + "\nTide", "a paragraph of its own under the task")
        shot(app, "gaps-undo-1-typed")

        let states = [before] + ["T", "Ti", "Tid"].map { before + "\n" + $0 }
        var presses = 0
        while text != before, presses < 4 {
            editor.typeKey("z", modifierFlags: .command)
            presses += 1
            XCTAssertTrue(states.contains(text), "Undo \(presses) leaves whole letters or the note as it was: \(text.debugDescription)")
        }
        print("[undo] \(presses) presses for one word under a task")
        XCTAssertEqual(text, before, "the note is as it was")
        shot(app, "gaps-undo-2-undone")
        for _ in 0..<presses { editor.typeKey("z", modifierFlags: [.command, .shift]) }
        XCTAssertEqual(text, before + "\nTide", "Redo gives the line and the word back")
    }
}
