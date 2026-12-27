import XCTest

/// A dialog that asks for words takes them as it opens, with no click in its
/// field. The keys go to the window, as a person's do, so a field without
/// the keyboard fails here.
final class DialogKeysFlowUITests: KoreFlowTestCase {
    private func text(_ note: String) -> String {
        let vault = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "")
        return (try? String(contentsOf: vault.appendingPathComponent(note), encoding: .utf8)) ?? ""
    }

    func testNewTypeTakesItsNameAsItOpens() {
        let app = launch()
        quickOpen(app, ">New type")
        let dialog = element(app, "kore.dialog")
        XCTAssertTrue(dialog.waitForExistence(timeout: 15), "New type opens")
        sleep(1)
        app.typeText("Dialogflow")
        shot(app, "dialog-new-type")
        app.typeText("\r")
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 10), "Return makes the type")
        XCTAssertTrue(element(app, "sidebar.type.dialogflow").waitForExistence(timeout: 15), "the sidebar lists it by the name typed")
    }

    func testEditTaskTakesItsWordsAsItOpens() {
        let app = launch(["-kore.mac.tasksView", "all"])
        menu(app, "Tasks")
        app.buttons["Search tasks"].firstMatch.click()
        let search = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Search or #tag…'")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10), "the search field opens")
        search.click()
        search.typeText("dialogflowbox")
        let task = app.staticTexts.matching(NSPredicate(format: "value CONTAINS 'dialogflowbox' OR label CONTAINS 'dialogflowbox'")).firstMatch
        XCTAssertTrue(task.waitForExistence(timeout: 30), "the Tasks page lists the seeded task")
        task.rightClick()
        app.menuItems["Edit…"].firstMatch.click()
        let dialog = element(app, "kore.dialog")
        XCTAssertTrue(dialog.waitForExistence(timeout: 10), "Edit task opens")
        sleep(1)
        app.typeText("Send the dialogflowcrate")
        shot(app, "dialog-edit-task")
        app.typeText("\r")
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 10), "Return saves the task")
        let end = Date().addingTimeInterval(15)
        while !text("Dialogflow errands.md").contains("crate"), Date() < end { usleep(300_000) }
        XCTAssertEqual(text("Dialogflow errands.md"), "# Dialogflow errands\n\n- [ ] Send the dialogflowcrate ^df0001\n", "the words typed took the old ones' place, once")
    }
}
