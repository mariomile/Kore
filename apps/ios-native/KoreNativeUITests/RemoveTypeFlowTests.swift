import XCTest

/// "Remove type…" on the real app: one question, the definition in the
/// vault's trash, the notes as they were, and an Undo that puts it all back.
final class RemoveTypeFlowTests: KoreFlowTestCase {
    private let ferry = "---\nkore: tag\nfolder: Ferries\nproperties:\n  - key: harbour\n    name: Harbour\n    type: text\n---\n# Ferry\n"
    private let morning = "---\ntags: [ferry]\nharbour: North quay\n---\n# Morning ferry\n"

    private func labelled(_ start: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    private func seed() throws {
        try write(ferry, to: "tags/ferry.md")
        try write(morning, to: "Ferries/Morning ferry.md")
        try write("---\ntags: [ferry]\n---\n# Night ferry\n", to: "Ferries/Night ferry.md")
        try write("# Groceries\n", to: "Groceries.md")
        try write("{\"pinned\": [{\"type\": \"ferry\"}, {\"folder\": \"Ferries\"}]}\n", to: ".kore.json")
        launch(theme: scheme)
        app.buttons["Notes"].firstMatch.tap()
    }

    private func answer(_ button: String) {
        let question = labelled("Remove the Ferry type?")
        XCTAssertTrue(question.waitForExistence(timeout: 8), "it asks first")
        XCTAssertTrue(labelled("Your 2 notes stay as they are and keep the #ferry tag.").exists, "and says what stays")
        shot("remove-type-question-\(button == "Cancel" ? "cancel" : "yes")")
        tap(app.buttons[button].firstMatch)
        XCTAssertTrue(question.waitForNonExistence(timeout: 5), "the question closes")
    }

    func testTheTypePageRemovesItsTypeAndUndoPutsItBack() throws {
        try seed()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Ferry'")).firstMatch)
        let settings = app.buttons["Ferry settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "the type's page")
        settings.tap()
        XCTAssertTrue(app.buttons["Remove type…"].firstMatch.waitForExistence(timeout: 5), "last in its menu")
        shot("remove-type-menu")
        app.buttons["Remove type…"].firstMatch.tap()
        answer("Cancel")
        XCTAssertNotNil(read("tags/ferry.md"), "Cancel touches nothing")

        settings.tap()
        app.buttons["Remove type…"].firstMatch.tap()
        answer("Remove type")
        wait("the definition leaves tags/") { read("tags/ferry.md") == nil }
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "with a way back")
        XCTAssertTrue(settings.waitForNonExistence(timeout: 5), "the page is the tag's now")
        XCTAssertTrue(labelled("Morning ferry").waitForExistence(timeout: 5), "with the same notes")
        XCTAssertFalse(labelled("Groceries").exists, "and no others")
        shot("remove-type-done")
        XCTAssertEqual(read("Ferries/Morning ferry.md"), morning, "a note is not touched")
        XCTAssertEqual(read(".kore.json")?.contains("\"type\""), false, "its pin is gone")

        undo.tap()
        wait("Undo puts the definition back as it was") { read("tags/ferry.md") == ferry }
        XCTAssertTrue(settings.waitForExistence(timeout: 8), "the page is the type's again")
        wait("and its pin") { read(".kore.json")?.contains("\"type\"") == true }
        shot("remove-type-undone")
    }

    func testAHoldOnTheHomeRemovesATypeToo() throws {
        try seed()
        let pinned = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Ferry'")).firstMatch
        XCTAssertTrue(pinned.waitForExistence(timeout: 10), "the pinned type")
        pinned.press(forDuration: 1.2)
        let remove = app.buttons["Remove type…"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "its hold menu has it")
        shot("remove-type-hold")
        remove.tap()
        answer("Remove type")
        wait("the definition leaves tags/") { read("tags/ferry.md") == nil }
        XCTAssertTrue(pinned.waitForNonExistence(timeout: 5), "the home no longer lists it")
        shot("remove-type-home")
    }
}
