import XCTest

/// Activity's Undo on the real app, on the history ci/seed-flows.py commits.
final class ActivityUndoFlowUITests: KoreFlowTestCase {
    private var vault: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "") }

    /// Activity, on the newest session of `agent`.
    private func openSession(of agent: String) -> XCUIApplication {
        let app = launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30))
        app.menuBars.menuItems["Activity"].click()
        let chip = app.buttons[agent].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 20), "the agent's chip shows")
        chip.click()
        element(app, "activity.session").click()
        XCTAssertTrue(app.buttons["Undo session"].firstMatch.waitForExistence(timeout: 10), "its session has Undo")
        return app
    }

    /// An agent renamed "Undo flow.md" and a new note took the old name since:
    /// undoing its session must refuse, name the note, and leave both files as
    /// they are. (Before: the renamed note was written over the new one and
    /// then trashed.)
    func testUndoRefusesToOverwriteANoteMadeAtTheOldName() throws {
        let oldName = vault.appending(path: "Undo flow.md"), newName = vault.appending(path: "Undo flow moved.md")
        let oldBefore = try String(contentsOf: oldName, encoding: .utf8), newBefore = try String(contentsOf: newName, encoding: .utf8)

        let app = openSession(of: "Flow agent")
        app.buttons["Undo session"].firstMatch.click()

        let left = element(app, "activity.undo.left")
        XCTAssertTrue(left.waitForExistence(timeout: 15), "the note is left as it is")
        let words = "\(left.label) \((left.value as? String) ?? "")"
        XCTAssertTrue(words.contains("a note is there again"), "and says why: \(words)")
        shot(app, "activity-undo-refused")
        XCTAssertEqual(try String(contentsOf: oldName, encoding: .utf8), oldBefore, "the new note is untouched")
        XCTAssertEqual(try String(contentsOf: newName, encoding: .utf8), newBefore, "the renamed note is still there")
    }

    /// Undo takes the agent's lines out and leaves the owner's; Put back
    /// brings them back where they were.
    func testUndoKeepsTheOwnersLinesAndPutBackReturnsTheAgents() throws {
        let before = try String(contentsOf: vault.appending(path: "Guests flow.md"), encoding: .utf8)
        XCTAssertTrue(before.contains("- Grace"), "the agent's lines are in the note")

        let app = openSession(of: "Guests agent")
        XCTAssertTrue(named(app, "Added who said yes").exists, "the session goes by its reason")
        // VoiceOver reads the mark and the words of a line as one: "added, - Grace".
        let line = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "- Grace", "- Grace")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 10), "and shows the lines it wrote")
        shot(app, "activity-session")

        app.buttons["Undo session"].firstMatch.click()
        XCTAssertEqual(waitForFile("Guests flow.md") { !$0.contains("Grace") }, "# Guests flow\n\n- Ada\n- Mum, from me\n", "only the agent's lines go")
        let putBack = app.buttons["Put back"].firstMatch
        XCTAssertTrue(putBack.waitForExistence(timeout: 10), "an undone session can be put back")
        shot(app, "activity-undone")

        putBack.click()
        XCTAssertEqual(waitForFile("Guests flow.md") { $0.contains("Grace") }, before, "every line is back in its place")
        XCTAssertTrue(app.buttons["Undo session"].firstMatch.waitForExistence(timeout: 10), "and it can be undone again")
    }

    /// Every agent's sessions in one list, by their reasons, and the lines of
    /// the one that is open: in both themes.
    func testASessionTellsWhyAndWhat() {
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme])
            XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30))
            app.menuBars.menuItems["Activity"].click()
            let row = app.buttons.matching(NSPredicate(format: "identifier == 'activity.session' AND label CONTAINS 'You asked who still has to send a logo'")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 20), "a session goes by its reason")
            row.click()
            let line = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Ask Giulia for the logos", "Ask Giulia for the logos")).firstMatch
            XCTAssertTrue(line.waitForExistence(timeout: 10), "and shows the lines it wrote")
            shot(app, "activity-agents-\(theme)")
            app.terminate()
        }
    }
}
