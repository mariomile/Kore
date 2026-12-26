import XCTest

/// Undo with two notes side by side on the real app: ⌘Z changes the note
/// with the caret, opening another note forgets nothing, and a task's box
/// clicked in the other note comes back too.
final class EditorHistoryFlowUITests: KoreFlowTestCase {
    private func editor(_ app: XCUIApplication, holding words: String) -> XCUIElement {
        app.textViews.matching(NSPredicate(format: "value CONTAINS %@", words)).firstMatch
    }

    private func reads(_ editor: XCUIElement, _ format: String, _ words: String, _ why: String) {
        let read = expectation(for: NSPredicate(format: "value \(format) %@", words), evaluatedWith: editor)
        XCTAssertEqual(XCTWaiter.wait(for: [read], timeout: 10), .completed, why)
    }

    func testEachNoteHasItsOwnUndo() {
        let app = launch()
        quickOpen(app, "Historyflow One")
        let one = editor(app, holding: "Harbour line")
        XCTAssertTrue(one.waitForExistence(timeout: 30), "the first note opens")
        one.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("\rlanternword")
        reads(one, "CONTAINS", "lanternword", "typed in the first note")

        menu(app, "Split Right")
        let launcher = app.textFields.matching(NSPredicate(format: "label == 'Open in this pane' OR placeholderValue BEGINSWITH 'Open a note'")).firstMatch
        XCTAssertTrue(launcher.waitForExistence(timeout: 10), "the split shows its launcher")
        launcher.click()
        launcher.typeText("Historyflow Two")
        sleep(1)
        launcher.typeText("\r")
        let two = editor(app, holding: "Orchard line")
        XCTAssertTrue(two.waitForExistence(timeout: 20), "the second note opens beside it")
        two.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("\rcopperword")
        reads(two, "CONTAINS", "copperword", "typed in the second note")

        // A box clicked in the first note while the caret is in the second.
        let box = app.checkBoxes["Task Historyflow task"]
        XCTAssertTrue(box.waitForExistence(timeout: 10), "the task's box shows")
        point(app, box.frame).click()
        reads(one, "CONTAINS", "- [ ] Historyflow task", "the click unticks it")
        app.typeKey("z", modifierFlags: .command)
        reads(one, "CONTAINS", "- [x] Historyflow task", "Undo ticks it again")
        shot(app, "history-task-back")

        // Opening the second note left the first one's Undo as it was.
        two.click()
        app.typeKey("z", modifierFlags: .command)
        sleep(1)
        XCTAssertFalse((two.value as? String ?? "").contains("copperword"), "Undo takes the second note's words")
        reads(one, "CONTAINS", "lanternword", "and leaves the first note alone")
        one.click()
        app.typeKey("z", modifierFlags: .command)
        sleep(1)
        XCTAssertFalse((one.value as? String ?? "").contains("lanternword"), "Undo works in the first note, opened before")
        shot(app, "history-both-back")
    }
}
