import XCTest

/// The fields a typed note has beyond its type, on the real app in light and
/// dark: closed in one line, added to the type, taken out of the note, hidden
/// for the type, each with Undo; and found in Edit type.
final class FieldsOutsideTypeFlowUITests: KoreFlowTestCase {
    private var vault: String { ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "" }
    private func file(_ path: String) -> String { (try? String(contentsOfFile: "\(vault)/\(path)", encoding: .utf8)) ?? "" }

    private func waits(_ why: String, until done: () -> Bool) {
        for _ in 0..<40 where !done() { usleep(250_000) }
        XCTAssertTrue(done(), why)
    }

    private func undo(_ app: XCUIApplication, _ notice: String) {
        XCTAssertTrue(named(app, notice).waitForExistence(timeout: 5), "a notice says “\(notice)”")
        element(app, "notice.undo").click()
    }

    func testFieldsOutsideTheTypeCloseJoinLeaveAndHide() {
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme]), note = "Crew flow \(theme).md"
            quickOpen(app, "Crew flow \(theme)")
            let loose = app.buttons["3 not in Crew"].firstMatch
            XCTAssertTrue(loose.waitForExistence(timeout: 30), "the note's own fields close in one line")
            XCTAssertTrue(app.buttons["3 empty"].firstMatch.exists, "beside the type's empty ones")
            XCTAssertFalse(app.textFields["status"].exists)
            shot(app, "outside-\(theme)-closed")
            let before = file(note), type = file("tags/crew.md")

            loose.click()
            let status = app.textFields["status"].firstMatch
            XCTAssertTrue(status.waitForExistence(timeout: 5), "the line opens under itself")
            let place = status.frame
            status.hover()
            sleep(1)
            XCTAssertEqual(status.frame, place, "the + shows without moving the value")
            shot(app, "outside-\(theme)-open")

            // Into the type: only the type's note is written.
            app.buttons.matching(NSPredicate(format: "label == 'Add to all Crew notes'")).allElementsBoundByIndex
                .min { abs($0.frame.midY - place.midY) < abs($1.frame.midY - place.midY) }?.click()
            XCTAssertTrue(app.buttons["2 not in Crew"].firstMatch.waitForExistence(timeout: 5), "status left the line")
            shot(app, "outside-\(theme)-joined")
            waits("the type declares it as a choice") { self.file("tags/crew.md").contains("key: status") && self.file("tags/crew.md").contains("type: select") }
            undo(app, "status is now on every Crew note")
            XCTAssertTrue(loose.waitForExistence(timeout: 5), "Undo takes it back out")
            waits("the type is as it was") { self.file("tags/crew.md") == type }
            XCTAssertEqual(file(note), before, "the note never changed")

            // Out of this note.
            pick(app, "Remove from this note", from: named(app, "category"))
            waits("the field is gone from the file") { !self.file(note).contains("category") }
            undo(app, "category removed from this note")
            waits("Undo puts the note back as it was") { self.file(note) == before }

            // Hidden for the type.
            pick(app, "Hide in Crew notes", from: named(app, "Company"))
            XCTAssertTrue(app.buttons["4 empty or hidden"].firstMatch.waitForExistence(timeout: 5), "it folds with the empty ones")
            waits("only for this type") { self.file(".kore.json").contains("hiddenInType") }
            shot(app, "outside-\(theme)-hidden")
            undo(app, "Company hidden in Crew notes")
            XCTAssertTrue(app.buttons["3 empty"].firstMatch.waitForExistence(timeout: 5), "Undo shows it again")

            // A new property says whose it is, and offers the note's own.
            app.buttons["Add a property"].firstMatch.click()
            XCTAssertTrue(named(app, "New property in Crew").waitForExistence(timeout: 5))
            XCTAssertTrue(app.popovers.buttons["status"].firstMatch.exists, "the note's own fields are one click away")
            app.typeText("Company")
            XCTAssertTrue(named(app, "Crew already has Company.").waitForExistence(timeout: 5), "a name in use says so")
            shot(app, "outside-\(theme)-add")
            app.typeKey(.escape, modifierFlags: [])
            app.terminate()
        }
    }

    func testEditTypeListsWhatItsNotesHold() {
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme])
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'sidebar.type.' AND identifier CONTAINS[c] 'crew'")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 30), "the sidebar lists the Crew type")
            row.click()
            pick(app, "Edit the type", from: app.menuButtons["More"].firstMatch)
            let editor = element(app, "type-editor"), add = app.buttons["Add status to Crew"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 10), "status is found in the type's notes")
            XCTAssertTrue(named(app, "In 5 notes \u{00B7} backlog, active").exists, "with how many hold it, and what")
            reveal(app, add)
            shot(app, "outside-\(theme)-edit-type")
            add.click()
            XCTAssertTrue(add.waitForNonExistence(timeout: 5), "added, it is a property of the draft")
            XCTAssertFalse(file("tags/crew.md").contains("status"), "nothing is written before Save")
            shot(app, "outside-\(theme)-edit-type-added")
            app.typeKey(.escape, modifierFlags: [])
            app.windows.buttons["Discard"].firstMatch.click()
            XCTAssertTrue(editor.waitForNonExistence(timeout: 5), "Discard closes the editor")
            app.terminate()
        }
    }
}
