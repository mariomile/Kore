import XCTest

/// Move to Trash on the real app: the note leaves its page and its tab at
/// once, a notice says so, and Undo brings back the note and the place.
/// (Before: the file went and the page stayed, as if nothing had happened.)
final class TrashFlowUITests: KoreFlowTestCase {
    private let folder = "Bin flow"
    private var vault: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "") }

    private func open(theme: String) -> XCUIApplication {
        let app = launch(["-kore.mac.sidebarTabs", "YES", "-kore.mac.notesLayout", "cards", "-kore.mac.theme", theme])
        openFolder(app)
        return app
    }

    private func openFolder(_ app: XCUIApplication) {
        let row = element(app, "sidebar.folder.\(folder)")
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the sidebar lists the seeded folder")
        row.click()
    }

    private func card(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "note.card").matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    /// The tab named `title` in the sidebar's Tabs shelf.
    private func tab(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.staticTexts.matching(identifier: "tabs.row.title").matching(NSPredicate(format: "label == %@ OR value == %@", title, title)).firstMatch
    }

    private func isInFolder(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: vault.appending(path: "\(folder)/\(name).md").path)
    }

    private func waitForFile(_ name: String, inFolder: Bool) -> Bool {
        for _ in 0..<40 where isInFolder(name) != inFolder { usleep(250_000) }
        return isInFolder(name) == inFolder
    }

    func testTheOpenNoteLeavesItsPageAndUndoBringsItBack() {
        let name = "- Trashflow harbor"
        let app = open(theme: "light")
        quickOpen(app, "Trashflow harbor")
        XCTAssertTrue(tab(app, name).waitForExistence(timeout: 15), "the note is open in its tab")
        shot(app, "trash-1-open")

        app.buttons["More"].firstMatch.click()
        let trash = named(app, "Move to Trash")
        XCTAssertTrue(trash.waitForExistence(timeout: 10), "the page's menu has Move to Trash")
        trash.click()
        let undo = element(app, "notice.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "a notice says it moved, with Undo")
        XCTAssertTrue(tab(app, name).waitForNonExistence(timeout: 5), "no tab is on the note any more")
        XCTAssertTrue(tab(app, folder).exists, "the tab went back to the page before")
        shot(app, "trash-2-moved-light")
        XCTAssertTrue(waitForFile(name, inFolder: false), "the file left its folder")
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.appending(path: ".trash/\(name).md").path), "and is in the vault's trash")

        undo.click()
        XCTAssertTrue(waitForFile(name, inFolder: true), "Undo puts the file back")
        XCTAssertTrue(tab(app, name).waitForExistence(timeout: 5), "and the page")
        // The page that came back is a live one: what is typed in it is saved.
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.click()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("\rTyped after Undo")
        let file = vault.appending(path: "\(folder)/\(name).md")
        let saved = expectation(for: NSPredicate { _, _ in
            (try? String(contentsOf: file, encoding: .utf8))?.contains("Typed after Undo") == true
        }, evaluatedWith: app)
        wait(for: [saved], timeout: 15)
        shot(app, "trash-3-undone")
    }

    /// From a list, with the note open in a tab behind: that tab closes too,
    /// and the Edit menu's Undo brings back both.
    func testANoteTrashedFromAListLeavesTheTabBehind() {
        let name = "Trashflow lantern"
        let app = open(theme: "dark")
        menu(app, "New Tab")
        quickOpen(app, name)
        XCTAssertTrue(tab(app, name).waitForExistence(timeout: 15), "the note is open in its tab")
        menu(app, "New Tab")
        openFolder(app)
        let row = card(app, name)
        XCTAssertTrue(row.waitForExistence(timeout: 15), "the folder shows the note")
        row.rightClick()
        app.menuItems["Move to Trash"].firstMatch.click()
        XCTAssertTrue(element(app, "notice.undo").waitForExistence(timeout: 5), "a notice says it moved, with Undo")
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "the card is gone")
        XCTAssertTrue(tab(app, name).waitForNonExistence(timeout: 5), "and no tab is on the note")
        XCTAssertTrue(card(app, "Trashflow kept").exists, "the page in front stays")
        shot(app, "trash-4-from-list-dark")
        XCTAssertTrue(waitForFile(name, inFolder: false), "the file left its folder")

        app.menuBars.menuBarItems["Edit"].firstMatch.click()
        // The menu names the step as it opens: a first look can still read "Undo".
        let undo = app.menuBars.menuItems.matching(NSPredicate(format: "title == 'Undo Move to Trash'")).firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "the Edit menu names what Undo takes back")
        undo.click()
        XCTAssertTrue(waitForFile(name, inFolder: true), "Undo puts the file back")
        XCTAssertTrue(row.waitForExistence(timeout: 5), "and its card")
        XCTAssertTrue(tab(app, name).waitForExistence(timeout: 5), "and its tab")
    }
}
