import XCTest

/// Finding a note on the real app: All notes in groups of days, its Show
/// menu, and a search filter picked by its name instead of typed.
final class FindNoteFlowUITests: KoreFlowTestCase {
    private func words(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "value == %@ OR label == %@", words, words)).firstMatch
    }

    func testAllNotesReadsInGroupsOfDays() {
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme, "-kore.mac.notesLayout", "list", "-kore.mac.notesSort", "updated", "-kore.mac.notesShow", "everything"], vault: "KORE_UITEST_RANK_VAULT")
            menu(app, "All Notes")
            let note = app.buttons["Day 1"].firstMatch
            XCTAssertTrue(note.waitForExistence(timeout: 20), "the notes are listed")
            XCTAssertTrue(words(app, "All notes").exists, "the page says its name")
            let today = words(app, "Today")
            XCTAssertTrue(today.exists, "notes written today are under Today")
            XCTAssertLessThan(today.frame.midY, note.frame.midY)
            XCTAssertFalse(words(app, "Snippet").exists, "no column titles")
            shot(app, "all-notes-\(theme)")
        }
    }

    func testAFilterIsPickedByName() {
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme], vault: "KORE_UITEST_RANK_VAULT")
            menu(app, "Quick Open…")
            let field = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Search notes'")).firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 10), "the search opens")
            app.buttons["Folder"].firstMatch.click()
            XCTAssertTrue(words(app, "Folders").waitForExistence(timeout: 10), "the vault's folders are listed")
            shot(app, "search-folders-\(theme)")
            // Typed on: the field kept the caret after what the filter wrote.
            app.typeText("Jour")
            XCTAssertTrue(words(app, "Journal").waitForExistence(timeout: 5), "typing narrows them")
            app.typeText("\r")
            XCTAssertEqual(field.value as? String, "path:Journal ", "Return completes the filter")
            app.typeText("mission")
            XCTAssertTrue(words(app, "Day 1").waitForExistence(timeout: 10), "the search is kept to that folder")
            XCTAssertTrue(words(app, "The Almanack").waitForNonExistence(timeout: 3), "a note elsewhere is left out")
            shot(app, "search-in-folder-\(theme)")
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(field.waitForNonExistence(timeout: 5), "Escape closes it")
        }
    }
}
