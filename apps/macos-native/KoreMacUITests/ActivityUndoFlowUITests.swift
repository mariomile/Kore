import XCTest

/// Activity's Undo on the real app (Astra report 01): an agent renamed a note
/// and a new note took the old name since; undoing the agent's sitting must
/// refuse, name the note, and leave both files as they are. (Before: the
/// renamed note was written over the new one and then trashed.)
final class ActivityUndoFlowUITests: KoreFlowTestCase {
    func testUndoRefusesToOverwriteANoteMadeAtTheOldName() throws {
        // CI seeds the history (macos-native-proto.yml): "Undo flow.md" is
        // renamed to "Undo flow moved.md" by "Flow agent", then a new
        // "Undo flow.md" is written.
        let vault = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "")
        let oldName = vault.appending(path: "Undo flow.md"), newName = vault.appending(path: "Undo flow moved.md")
        let oldBefore = try String(contentsOf: oldName, encoding: .utf8), newBefore = try String(contentsOf: newName, encoding: .utf8)

        let app = launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30))
        app.menuBars.menuItems["Activity"].click()

        let agent = app.buttons["Flow agent"].firstMatch
        XCTAssertTrue(agent.waitForExistence(timeout: 20), "the agent's chip shows")
        agent.click()
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 10), "the agent's sitting has Undo")
        undo.click()
        let confirm = app.buttons["Undo changes"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "the dialog asks first")
        confirm.click()

        XCTAssertTrue(element(app, "activity.undo.left").waitForExistence(timeout: 15), "the note is left as it is")
        XCTAssertTrue(app.staticTexts["a note is there again"].exists, "and says why")
        shot(app, "activity-undo-refused")
        XCTAssertEqual(try String(contentsOf: oldName, encoding: .utf8), oldBefore, "the new note is untouched")
        XCTAssertEqual(try String(contentsOf: newName, encoding: .utf8), newBefore, "the renamed note is still there")
    }
}
