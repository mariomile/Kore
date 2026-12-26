import XCTest

/// The left and right arrows from a list item's first word, on the real app:
/// a letter typed after each walk shows where the caret is.
final class ArrowFlowUITests: KoreFlowTestCase {
    func testLeftAndRightWalkFromAnItemsFirstWord() {
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme])
            quickOpen(app, "Arrow flow \(theme)")
            let editor = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Quay at noon'")).firstMatch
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

    /// Bold words and a link that open an item are walked letter by letter:
    /// their marks take no press, and nothing is typed inside them.
    func testTheArrowsGoOverMarksOutOfSight() {
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme])
            quickOpen(app, "Mark flow \(theme)")
            let editor = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Quay at noon'")).firstMatch
            XCTAssertTrue(editor.waitForExistence(timeout: 30), "the note opens")
            sleep(1)
            editor.click()
            func walk(_ keys: [(XCUIKeyboardKey, XCUIElement.KeyModifierFlags)], gives bold: String, _ link: String, _ name: String) {
                for (key, flags) in keys { app.typeKey(key, modifierFlags: flags) }
                shot(app, "arrows-\(theme)-marks-\(name)")
                app.typeText("x")
                XCTAssertEqual(editor.value as? String, "- \(bold)\n- \(link)\n- Quay at noon\n", "\(theme), \(name)")
            }
            let dawn = "**Dawn** watch", recipes = "[[Recipes]] first"
            let right = (XCUIKeyboardKey.rightArrow, XCUIElement.KeyModifierFlags()), left = (XCUIKeyboardKey.leftArrow, XCUIElement.KeyModifierFlags())
            walk([(.upArrow, .command), right], gives: "**Dxawn** watch", recipes, "one-letter")
            app.typeKey(.delete, modifierFlags: [])
            walk([right, right, right, right], gives: "**Dawn** xwatch", recipes, "past-the-bold")
            app.typeKey(.delete, modifierFlags: [])
            walk([left, left], gives: "**Dawxn** watch", recipes, "back-into-the-bold")
            app.typeKey(.delete, modifierFlags: [])
            app.typeKey(.leftArrow, modifierFlags: .command)
            for _ in 0..<2 { app.typeKey(.rightArrow, modifierFlags: .shift) }
            shot(app, "arrows-\(theme)-marks-shift-two-letters")
            walk([(.rightArrow, .command), right, right], gives: dawn, "[[Rxecipes]] first", "into-the-link")
            app.terminate()
        }
    }

    /// Shift with the arrows takes the first letters and nothing before them:
    /// what is typed over them leaves the item's mark whole.
    func testShiftSelectsFromAnItemsFirstWord() {
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme])
            quickOpen(app, "Shift flow \(theme)")
            let editor = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Quay at noon'")).firstMatch
            XCTAssertTrue(editor.waitForExistence(timeout: 30), "the note opens")
            sleep(1)
            editor.click()
            app.typeKey(.upArrow, modifierFlags: .command)
            for _ in 0..<3 { app.typeKey(.rightArrow, modifierFlags: .shift) }
            app.typeKey(.leftArrow, modifierFlags: .shift)
            shot(app, "arrows-\(theme)-shift-two-letters")
            app.typeText("x")
            XCTAssertEqual(editor.value as? String, "- [x] xne and reef\n- Quay at noon\n", "\(theme), two letters")
            app.typeKey(.leftArrow, modifierFlags: .command)
            app.typeKey(.rightArrow, modifierFlags: [.shift, .option])
            shot(app, "arrows-\(theme)-shift-one-word")
            app.typeText("y")
            XCTAssertEqual(editor.value as? String, "- [x] y and reef\n- Quay at noon\n", "\(theme), one word")
            app.terminate()
        }
    }

    /// The arrows walk through a link already written: its menu stays shut, so
    /// down goes on to the next line. A new link typed there still opens it.
    func testTheArrowsWalkThroughALink() {
        let app = launch(["-kore.mac.theme", "dark"])
        quickOpen(app, "Link walk")
        let editor = app.textViews.matching(NSPredicate(format: "value CONTAINS 'by the pier'")).firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 30), "the note opens")
        sleep(1)
        editor.click()
        func lines() -> [String] { (editor.value as? String ?? "").components(separatedBy: "\n") }
        let link = "## [[Recipes]] by the pier"
        app.typeKey(.upArrow, modifierFlags: .command)
        app.typeKey(.rightArrow, modifierFlags: .command)
        for _ in 0..<5 { app.typeKey(.rightArrow, modifierFlags: []) }
        shot(app, "arrows-inside-a-link")
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeText("x")
        XCTAssertEqual(lines().first { $0.hasPrefix("##") }, link, "the link is as it was")
        XCTAssertEqual(lines().filter { $0.contains("Low") || $0.contains("noon") }.first?.contains("x"), true, "down goes to the line below: \(lines())")
        app.typeKey(.delete, modifierFlags: [])
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText(" [[Recip")
        sleep(1)
        shot(app, "arrows-a-link-typed")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(lines().contains { $0.contains("[[Recipes]]") && !$0.hasPrefix("##") }, "a link typed opens the menu, and Return picks: \(lines())")
    }
}
