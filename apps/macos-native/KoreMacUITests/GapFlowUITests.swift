import XCTest

/// Room around an X post's card (Mario 2026-12-20: "Perché non posso mettere
/// uno spazio tra questi blocchi? In particolare prima del post x", on the
/// iPhone and the Mac): Return at the card's end starts the next item under
/// it, and an empty line made above the card stays once the caret leaves it
/// (EditorCore/BlockGaps, Tauri's K blank lines = 1 break + K-1 empty lines).
final class GapFlowUITests: KoreFlowTestCase {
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
        quickOpen(app, "Gaps sample")
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "the note opens")
        sleep(1)
        var text: String { (editor.value as? String) ?? "" }
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).click()
        editor.typeText("- Harbour")
        for _ in 1...3 { editor.typeKey(.return, modifierFlags: []) }
        XCTAssertTrue(text.hasSuffix("- Harbour\n\n\n"), "out of the list and a line further: \(text.debugDescription)")
        shot(app, "gaps-steps-1-empty-line")
        editor.typeText("Tide")
        XCTAssertTrue(text.hasSuffix("- Harbour\n\n\nTide"), "the word is on the caret's line: \(text.debugDescription)")
        shot(app, "gaps-steps-2-word")
        for _ in 1...4 { editor.typeKey(.delete, modifierFlags: []) }
        XCTAssertTrue(text.hasSuffix("- Harbour\n\n\n"), "deleted, the lines are as before: \(text.debugDescription)")
        shot(app, "gaps-steps-3-deleted")
    }
}
