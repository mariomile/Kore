import XCTest

/// Where Undo leaves the caret on the real app: AppKit selects what it puts
/// back only in the window that has the keys, so no unit test sees it. The
/// next words go where they show, never into the marker Kore hides.
final class UndoCaretFlowUITests: KoreFlowTestCase {
    func testWordsTypedAfterUndoLeaveTheMarkersWhole() {
        let app = launch()
        let start = { app.typeKey(.leftArrow, modifierFlags: .command) }, end = { app.typeKey(.downArrow, modifierFlags: .command) }
        check(app, "Seawall return", "# new Seawall return\n") { start(); app.typeText("\r") }
        check(app, "Seawall title", "# new Seawall title\n") { start(); app.typeKey(.delete, modifierFlags: []) }
        check(app, "Seawall items", "- one\n- new two") { end(); start(); app.typeText("\t") }
        check(app, "Seawall box", "- [ ] Seawall task\n\nHarbour.new ") {
            end()
            self.point(app, app.checkBoxes["Task Seawall task"].frame).click()
        }
    }

    /// Opens `note`, makes `edit`, undoes it and types "new ".
    private func check(_ app: XCUIApplication, _ note: String, _ expected: String, edit: () -> Void) {
        quickOpen(app, note)
        let editor = app.textViews.matching(NSPredicate(format: "value BEGINSWITH %@", "# " + note)).firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 20), "\(note) opens")
        let before = editor.value as? String
        edit()
        sleep(1)
        let text = app.textViews.firstMatch
        XCTAssertNotEqual(text.value as? String, before, "\(note): the edit is made")
        app.typeKey("z", modifierFlags: .command)
        sleep(1)
        XCTAssertEqual(text.value as? String, before, "\(note): Undo takes it back")
        app.typeText("new ")
        sleep(1)
        let after = text.value as? String ?? ""
        XCTAssertTrue(after.contains(expected), "\(note), typed after Undo: \(after.debugDescription)")
    }
}
