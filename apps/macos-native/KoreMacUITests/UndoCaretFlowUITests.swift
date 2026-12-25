import XCTest

/// Where Undo leaves the caret on the real app: AppKit selects what it puts
/// back only in the window that has the keys, so no unit test sees it. The
/// next words go where they show, never into the marker Kore hides.
final class UndoCaretFlowUITests: KoreFlowTestCase {
    private var isProbe = false

    func testProbeWithoutTheCure() {
        isProbe = true
        run(launch(["-KoreNoUndoCure", "YES"]), "Tidemark")
    }

    func testWordsTypedAfterUndoLeaveTheMarkersWhole() {
        run(launch(), "Seawall")
    }

    private func run(_ app: XCUIApplication, _ kind: String) {
        let start = { app.typeKey(.leftArrow, modifierFlags: .command) }, end = { app.typeKey(.downArrow, modifierFlags: .command) }
        check(app, "\(kind) return", "# new \(kind) return\n") { start(); app.typeText("\r") }
        check(app, "\(kind) title", "# new \(kind) title\n") { start(); app.typeKey(.delete, modifierFlags: []) }
        check(app, "\(kind) items", "- one\n- new two") { end(); start(); app.typeText("\t") }
        check(app, "\(kind) box", "- [ ] \(kind) task\n\nHarbour.new ") {
            end()
            self.point(app, app.checkBoxes["Task \(kind) task"].frame).click()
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
        print("[undo caret] \(isProbe ? "NO CURE" : "CURE") \(note): \(after.debugDescription)")
        if isProbe { return }
        XCTAssertTrue(after.contains(expected), "\(note), typed after Undo: \(after.debugDescription)")
    }
}
