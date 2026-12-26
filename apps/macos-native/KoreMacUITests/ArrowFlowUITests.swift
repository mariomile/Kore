import XCTest

/// The left and right arrows from a list item's first word, on the real app:
/// a letter typed after each walk shows where the caret is.
final class ArrowFlowUITests: KoreFlowTestCase {
    func testLeftAndRightWalkFromAnItemsFirstWord() {
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme])
            quickOpen(app, "Arrow flow \(theme)")
            let editor = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Dune and reef'")).firstMatch
            XCTAssertTrue(editor.waitForExistence(timeout: 30), "the note opens")
            sleep(1)
            editor.click()
            func walk(_ keys: [(XCUIKeyboardKey, XCUIElement.KeyModifierFlags)], gives first: String, _ second: String, _ name: String) {
                for (key, flags) in keys { app.typeKey(key, modifierFlags: flags) }
                shot(app, "arrows-\(theme)-\(name)")
                app.typeText("x")
                XCTAssertEqual(editor.value as? String, "- \(first)\n- [x] \(second)\n- Quay at noon\n", "\(theme), \(name)")
                app.typeKey(.delete, modifierFlags: [])
            }
            let dune = "Dune and reef", sail = "Sail to the cape"
            walk([(.upArrow, .command), (.rightArrow, [])], gives: "Dxune and reef", sail, "one-letter")
            walk([(.leftArrow, .command), (.rightArrow, []), (.rightArrow, []), (.rightArrow, [])], gives: "Dunxe and reef", sail, "three-letters")
            walk([(.leftArrow, .command), (.rightArrow, .option)], gives: "Dunex and reef", sail, "one-word")
            walk([(.rightArrow, .command), (.rightArrow, []), (.rightArrow, [])], gives: dune, "Sxail to the cape", "task-one-letter")
            walk([(.leftArrow, .command), (.leftArrow, [])], gives: "Dune and reefx", sail, "line-above")
            walk([(.rightArrow, []), (.rightArrow, [])], gives: dune, "Sxail to the cape", "back-into-the-task")
            app.terminate()
        }
    }
}
