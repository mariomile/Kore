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
        XCTAssertTrue(app.buttons["Add a property"].waitForNonExistence(timeout: 5), "folded, the rows are gone")
        shot(app, "fields-folded")
        show.click()
        XCTAssertTrue(hide.waitForExistence(timeout: 5), "the panel opens again")
        XCTAssertTrue(app.buttons["Add a property"].exists, "open, the rows are back")
    }

    /// The properties under a `# ` title fold and open with the full motion.
    /// Where the body stands is `PageFoldTests`' to measure; the pictures
    /// here are looked at.
    func testThePanelUnderATitleFoldsWithTheFullMotion() {
        let app = launch(["-KoreFullMotion", "YES"])
        quickOpen(app, "Episode flow")
        let hide = app.buttons["Hide properties"].firstMatch
        XCTAssertTrue(hide.waitForExistence(timeout: 30), "the panel is open")
        shot(app, "fold-open")
        hide.click()
        let show = app.buttons["Show properties"].firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 5), "the folded panel is one line")
        sleep(1)
        shot(app, "fold-closed")
        show.click()
        XCTAssertTrue(hide.waitForExistence(timeout: 5), "the panel opens again")
        sleep(1)
        shot(app, "fold-open-again")
    }

    /// A field's name menu hides it from every note: it folds with the empty
    /// one behind "2 more", and Show in notes brings it back.
    func testAFieldHidesFromNotesAndShowsAgain() {
        let app = launch()
        _ = open(app)
        XCTAssertTrue(app.buttons["1 empty"].firstMatch.waitForExistence(timeout: 10), "the empty field folds")
        let owner = named(app, "owner")
        XCTAssertTrue(owner.waitForExistence(timeout: 10), "the owner field shows")
        pick(app, "Hide in notes", from: owner)
        let more = app.buttons["2 more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10), "the hidden field folds with the empty one")
        shot(app, "fields-hidden")
        more.click()
        let shown = named(app, "owner")
        XCTAssertTrue(shown.waitForExistence(timeout: 5), "unfolded, the hidden field shows")
        pick(app, "Show in notes", from: shown)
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
        let agent = named(app, "agent")
        XCTAssertTrue(agent.waitForExistence(timeout: 30), "the agent field shows")
        let runs = named(app, "runs")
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

    /// A note with nothing under its title keeps its order while empty lines
    /// come and go: title, properties, text, backlinks, none over another.
    func testEmptyLinesNeverMoveThePropertiesOfAnEmptyNote() {
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme])
            quickOpen(app, "Harbour plan")
            let editor = app.textViews.firstMatch, add = app.buttons["Add a property"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 30), "the properties show")
            // The page's own row, not the sidebar's.
            let links = editor.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Tide table' OR value CONTAINS 'Tide table'")).firstMatch
            XCTAssertTrue(links.waitForExistence(timeout: 20), "the backlinks show")
            let place = add.frame.minY
            func check(_ step: String, _ ending: String) {
                sleep(1)
                XCTAssertTrue((editor.value as? String ?? "").hasSuffix("# Harbour plan" + ending), "\(step): the keys reached the note: \(String(describing: editor.value))")
                shot(app, "empty-note-\(theme)-\(step)")
                XCTAssertEqual(add.frame.minY, place, accuracy: 1, "\(step): the properties stay under the title")
                XCTAssertGreaterThan(links.frame.minY, add.frame.maxY, "\(step): the backlinks are under the properties")
            }
            check("opened", "\n")
            // The empty page under the backlinks: the caret goes to the note's end.
            editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).click()
            app.typeKey(.downArrow, modifierFlags: .command)
            app.typeText("\r\r\r")
            check("three-lines", "\n\n\n\n")
            // Back over the last newline too: the title ends the note.
            for _ in 0..<4 { app.typeKey(.delete, modifierFlags: []) }
            check("title-only", "")
            // Return at the end of a heading starts a bullet.
            app.typeText("\r")
            check("one-bullet", "\n- ")
            app.terminate()
        }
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
