import XCTest

/// "Remove type…" on the real app: one question, the definition in the
/// vault's trash, the notes as they were, and an Undo that puts it all back.
/// The type (tags/lantern.md) is seeded for this flow alone.
final class RemoveTypeFlowUITests: KoreFlowTestCase {
    private func onDisk(_ rel: String) -> String? { try? String(contentsOf: testVault.appendingPathComponent(rel), encoding: .utf8) }

    private func wait(_ what: String, until condition: () -> Bool) {
        let end = Date().addingTimeInterval(15)
        while !condition(), Date() < end { usleep(300_000) }
        XCTAssertTrue(condition(), what)
    }

    private func answer(_ app: XCUIApplication, _ button: String) {
        let dialog = element(app, "kore.dialog")
        XCTAssertTrue(dialog.waitForExistence(timeout: 10), "it asks first")
        XCTAssertTrue(named(app, "Remove the Lantern type?").exists, "by the type's name")
        let words = app.descendants(matching: .any).matching(NSPredicate(format: "value BEGINSWITH %@ OR label BEGINSWITH %@", "Your 2 notes stay as they are", "Your 2 notes stay as they are")).firstMatch
        XCTAssertTrue(words.exists, "and says what stays")
        dialog.buttons[button].firstMatch.click()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5), "the question closes")
    }

    func testRemovingATypeFromItsPageAndTheSidebar() throws {
        for theme in ["light", "midnight"] {
            let definition = try XCTUnwrap(onDisk("tags/lantern.md"), "the seeded type")
            let note = try XCTUnwrap(onDisk("Lanternflow red.md"))
            let app = launch(["-kore.mac.theme", theme])
            let row = element(app, "sidebar.type.lantern")
            XCTAssertTrue(row.waitForExistence(timeout: 30), "the sidebar lists it")
            revealInSidebar(app, row)
            row.click()
            let table = element(app, "type.column.title")
            XCTAssertTrue(table.waitForExistence(timeout: 20), "its page")

            named(app, "More").click()
            sleep(1)
            shot(app, "remove-type-menu-\(theme)")
            pickOpen(app, "Remove type…")
            shot(app, "remove-type-question-\(theme)")
            answer(app, "Cancel")
            XCTAssertEqual(onDisk("tags/lantern.md"), definition, "Cancel touches nothing")

            pick(app, "Remove type…", from: named(app, "More"))
            answer(app, "Remove type")
            wait("the definition leaves tags/") { onDisk("tags/lantern.md") == nil }
            let undo = app.buttons["Undo"].firstMatch
            XCTAssertTrue(undo.waitForExistence(timeout: 5), "with a way back")
            XCTAssertTrue(row.waitForNonExistence(timeout: 10), "the sidebar lets it go")
            XCTAssertTrue(named(app, "Lanternflow red").exists, "the tag's page has the same notes")
            shot(app, "remove-type-done-\(theme)")
            XCTAssertEqual(onDisk("Lanternflow red.md"), note, "a note is not touched")
            undo.click()
            wait("Undo puts the definition back as it was") { onDisk("tags/lantern.md") == definition }
            XCTAssertTrue(table.waitForExistence(timeout: 10), "the page is the type's again")
            shot(app, "remove-type-undone-\(theme)")

            // From the sidebar, with ⌘Z's own way back.
            XCTAssertTrue(row.waitForExistence(timeout: 10), "the sidebar has it again")
            row.rightClick()
            let remove = app.menuItems["Remove type…"].firstMatch
            XCTAssertTrue(remove.waitForExistence(timeout: 5), "its right-click menu has it")
            shot(app, "remove-type-sidebar-\(theme)")
            remove.click()
            answer(app, "Remove type")
            wait("the definition leaves tags/ again") { onDisk("tags/lantern.md") == nil }
            sleep(2)
            app.typeKey("z", modifierFlags: .command)
            wait("⌘Z puts it back") { onDisk("tags/lantern.md") == definition }
            app.terminate()
        }
    }
}
