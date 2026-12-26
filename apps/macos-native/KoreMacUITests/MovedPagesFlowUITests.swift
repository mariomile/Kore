import XCTest

/// A note's page goes where the note goes, on the real app: renamed from a
/// list, the tab behind has the new name and saves there; deleted by another
/// app, its tab closes and a notice says why. (Before: both pages stayed on
/// a path with nothing there, and what was typed in the first was lost.)
final class MovedPagesFlowUITests: KoreFlowTestCase {
    private let folder = "Bin flow"
    private var vault: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "") }

    private func open(theme: String) -> XCUIApplication {
        launch(["-kore.mac.sidebarTabs", "YES", "-kore.mac.notesLayout", "cards", "-kore.mac.theme", theme])
    }

    /// The tab named `title` in the sidebar's Tabs shelf.
    private func tab(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.staticTexts.matching(identifier: "tabs.row.title").matching(NSPredicate(format: "label == %@ OR value == %@", title, title)).firstMatch
    }

    private func text(_ path: String) -> String? { try? String(contentsOf: vault.appending(path: path), encoding: .utf8) }

    private func wait(_ what: String, _ check: @escaping () -> Bool) {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in check() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [met], timeout: 20), .completed, what)
    }

    /// Opens the note in the tab in front and types at its end.
    private func type(_ words: String, in app: XCUIApplication) {
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "the note is open")
        sleep(1)
        editor.click()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("\r" + words)
    }

    func testARenamedNoteKeepsItsTabBehindAndItsWords() {
        let app = open(theme: "light")
        quickOpen(app, "Movedflow ferry")
        XCTAssertTrue(tab(app, "Movedflow ferry").waitForExistence(timeout: 15), "the note is open in its tab")
        menu(app, "New Tab")
        let row = element(app, "sidebar.folder.\(folder)")
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the sidebar lists the seeded folder")
        row.click()
        let card = app.descendants(matching: .any).matching(identifier: "note.card").matching(NSPredicate(format: "label CONTAINS %@", "Movedflow ferry")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15), "the folder shows the note")
        card.rightClick()
        app.menuItems["Rename…"].firstMatch.click()
        let field = element(app, "kore.dialog").textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Kore asks for the new name")
        field.typeKey("a", modifierFlags: .command)
        field.typeText("Movedflow launch\r")

        wait("the file has the new name") { self.text("\(self.folder)/Movedflow launch.md") != nil }
        wait("the links to it follow, by name and by path") {
            self.text("Movedflow guide.md")?.contains("[[Movedflow launch]] and [[\(self.folder)/Movedflow launch|the boat]]") == true
        }
        let renamed = tab(app, "Movedflow launch")
        XCTAssertTrue(renamed.waitForExistence(timeout: 5), "the tab behind has it too")
        XCTAssertFalse(tab(app, "Movedflow ferry").exists, "and no tab has the old one")
        renamed.click()
        type("Typed after the rename", in: app)
        wait("what is typed there is saved") { self.text("\(self.folder)/Movedflow launch.md")?.contains("Typed after the rename") == true }
        XCTAssertNil(text("\(folder)/Movedflow ferry.md"), "nothing is written at the old name")
        shot(app, "moved-1-renamed-light")
    }

    /// `ci/flow-agent.py` deletes the note once its word is typed in another.
    func testANoteDeletedByAnotherAppClosesItsTabAndSaysSo() {
        let app = open(theme: "dark")
        quickOpen(app, "Movedflow anchor")
        let gone = tab(app, "Movedflow anchor")
        XCTAssertTrue(gone.waitForExistence(timeout: 15), "the note is open in its tab")
        menu(app, "New Tab")
        quickOpen(app, "Agentdelete flow")
        XCTAssertTrue(tab(app, "Agentdelete flow").waitForExistence(timeout: 15), "the other note is open")
        type("agentgo", in: app)
        wait("the other app deleted it") { self.text("\(self.folder)/Movedflow anchor.md") == nil }
        let notice = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "moved or deleted by another", "moved or deleted by another")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 5), "a notice says why its tab closes")
        shot(app, "moved-2-deleted-dark")
        XCTAssertTrue(gone.waitForNonExistence(timeout: 5), "and its tab is closed")
        XCTAssertTrue(tab(app, "Agentdelete flow").exists, "the page in front stays")
    }
}
