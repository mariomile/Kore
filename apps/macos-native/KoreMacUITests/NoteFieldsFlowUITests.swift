import XCTest

/// A note's properties and its drawn title on the real app (Mario
/// 2026-12-20: no way to hide the properties, the title could be selected
/// but not edited). The seeded "Fields flow" note has no `# ` line and three
/// fields, one of them empty.
final class NoteFieldsFlowUITests: KoreFlowTestCase {
    private func open(_ app: XCUIApplication, _ name: String = "Fields flow") -> XCUIElement {
        quickOpen(app, name)
        let title = element(app, "note.title")
        XCTAssertTrue(title.waitForExistence(timeout: 30), "the note shows its drawn title")
        return title
    }

    /// Hide properties folds the whole panel to one line, which opens it again.
    func testThePanelFoldsAwayAndComesBack() {
        let app = launch()
        _ = open(app)
        let hide = app.buttons["Hide properties"].firstMatch
        XCTAssertTrue(hide.waitForExistence(timeout: 10), "the panel offers Hide properties")
        hide.click()
        let show = app.buttons["Show properties"].firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 5), "the folded panel is one line")
        XCTAssertFalse(app.buttons["Add a property"].exists, "folded, the rows are gone")
        shot(app, "fields-folded")
        show.click()
        XCTAssertTrue(hide.waitForExistence(timeout: 5), "the panel opens again")
        XCTAssertTrue(app.buttons["Add a property"].exists, "open, the rows are back")
    }

    /// A field's name menu hides it from every note: it folds with the empty
    /// one behind "2 more", and Show in notes brings it back.
    func testAFieldHidesFromNotesAndShowsAgain() {
        let app = launch()
        _ = open(app)
        XCTAssertTrue(app.buttons["1 empty"].firstMatch.waitForExistence(timeout: 10), "the empty field folds")
        let owner = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'owner'")).firstMatch
        XCTAssertTrue(owner.waitForExistence(timeout: 10), "the owner field shows")
        owner.click()
        let hide = app.menuItems["Hide in notes"].firstMatch
        XCTAssertTrue(hide.waitForExistence(timeout: 5), "the name menu offers Hide in notes")
        hide.click()
        let more = app.buttons["2 more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10), "the hidden field folds with the empty one")
        shot(app, "fields-hidden")
        more.click()
        let shown = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'owner'")).firstMatch
        XCTAssertTrue(shown.waitForExistence(timeout: 5), "unfolded, the hidden field shows")
        shown.click()
        let back = app.menuItems["Show in notes"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "a hidden field offers Show in notes")
        back.click()
        app.buttons["Show less"].firstMatch.click()
        XCTAssertTrue(app.buttons["1 empty"].firstMatch.waitForExistence(timeout: 10), "shown again, only the empty field folds")
    }

    /// A long list (an episode's `runs:`) wraps inside the value column: the
    /// other fields stay on the page, beside the window's leading edge
    /// (Mario 2026-12-21: the run pills spanned the window, every other row
    /// was pushed off the left edge and the page showed a hole).
    func testALongListWrapsAndKeepsTheOtherFields() {
        let app = launch()
        quickOpen(app, "Episode flow")
        let agent = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'agent'")).firstMatch
        XCTAssertTrue(agent.waitForExistence(timeout: 30), "the agent field shows")
        let runs = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'runs'")).firstMatch
        XCTAssertTrue(runs.waitForExistence(timeout: 10), "the runs field shows")
        let window = app.windows.firstMatch.frame
        let body = app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS 'Episode flow body' OR label CONTAINS 'Episode flow body'")).firstMatch
        shot(app, "fields-long-list")
        XCTAssertTrue(window.contains(agent.frame), "the agent field sits inside the window: \(agent.frame) in \(window)")
        XCTAssertTrue(window.contains(runs.frame), "the runs field sits inside the window: \(runs.frame) in \(window)")
        // The wrapped list is measured at its real height, so the panel (and
        // the text under it, placed by the panel's height) grows with it.
        let list = app.buttons["runs"].firstMatch
        XCTAssertTrue(list.exists, "the runs value is one button")
        XCTAssertGreaterThan(list.frame.height, 100, "twelve runs wrap over several lines: \(list.frame)")
        let add = app.buttons["Add a property"].firstMatch
        XCTAssertTrue(add.exists, "the panel ends with Add a property")
        XCTAssertGreaterThanOrEqual(add.frame.minY, list.frame.maxY - 1, "the panel grows with the list")
        XCTAssertTrue(body.waitForExistence(timeout: 5), "the body shows")
    }

    /// The drawn title takes the keyboard: typed, Enter renames the note
    /// (its own seeded note, so the other flows keep theirs).
    func testTheDrawnTitleIsEditable() {
        let app = launch()
        let title = open(app, "Title flow")
        title.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("Title flow renamed\r")
        sleep(2)
        shot(app, "fields-title")
        let renamed = app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS 'Title flow renamed' OR label CONTAINS 'Title flow renamed'")).firstMatch
        XCTAssertTrue(renamed.waitForExistence(timeout: 15), "the new name shows on the page")
    }
}
