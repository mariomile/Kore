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

        // The card's end (the note's end): Return starts the next item. A
        // click under the text gives the editor the keyboard.
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).click()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeKey(.return, modifierFlags: [])
        editor.typeText("Next link")
        sleep(1)
        XCTAssertTrue(text.hasSuffix("cares.\n- Next link"), "the next item, not a new quote line: \(text.debugDescription)")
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
}
