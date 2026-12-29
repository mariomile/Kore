import XCTest

/// What a person does by hand to a live page and a canvas on the Mac: found on
/// its page, another name, the trash, and back with Undo. ci/seed-flows.py
/// writes them: the runner can't write in the vault.
final class FileChangesFlowUITests: KoreFlowTestCase {
    private func isThere(_ path: String) -> Bool { FileManager.default.fileExists(atPath: flowRoot().appending(path: path).path) }

    private func card(_ app: XCUIApplication, _ kind: String, _ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: kind).matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    private func menu(_ app: XCUIApplication, of card: XCUIElement, _ command: String, shot tag: String? = nil) {
        XCTAssertTrue(card.waitForExistence(timeout: 15), "\(card) is there")
        card.rightClick()
        let item = app.menuItems[command].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "its menu has \(command)")
        if let tag { shot(app, tag) }
        item.click()
    }

    private func undo(_ app: XCUIApplication, shot tag: String) {
        let undo = element(app, "notice.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "a notice offers Undo")
        shot(app, tag)
        undo.click()
    }

    func testALivePageIsFoundRenamedTrashedAndPutBack() {
        let file = "Pages/Quietflow.html"
        let app = launch()
        quickOpen(app, "Live pages")
        let page = card(app, "livePages.page", "Quietflow")
        menu(app, of: page, "Rename…", shot: "live-pages")
        answerDialog(app, "Quietflow asleep")
        let renamed = card(app, "livePages.page", "Quietflow asleep")
        XCTAssertTrue(renamed.waitForExistence(timeout: 10), "the page has its new name")
        XCTAssertTrue(noteText(file).contains(#""name":"Quietflow asleep""#), "in its own file")
        XCTAssertTrue(noteText(file).contains("<h1>Quietflow</h1>"), "and nothing else of it changed")

        menu(app, of: renamed, "Move to Trash")
        XCTAssertTrue(renamed.waitForNonExistence(timeout: 10), "it left the page")
        XCTAssertFalse(isThere(file))
        undo(app, shot: "live-pages-undo")
        XCTAssertTrue(renamed.waitForExistence(timeout: 10), "Undo puts it back")
        XCTAssertTrue(isThere(file))
    }

    func testACanvasIsRenamedAndTrashedAndItsLinksFollow() {
        let app = launch()
        quickOpen(app, "Canvases")
        menu(app, of: card(app, "canvases.canvas", "Quayflow"), "Rename…", shot: "canvas-menu")
        answerDialog(app, "Northflow")
        let renamed = card(app, "canvases.canvas", "Northflow")
        XCTAssertTrue(renamed.waitForExistence(timeout: 10), "the board has its new name")
        XCTAssertTrue(comesTrue { self.noteText("Knowledge/Quayflow plan.md").contains("[[Knowledge/Northflow.canvas]]") }, "the note that links to it follows")

        menu(app, of: renamed, "Move to Trash")
        XCTAssertTrue(renamed.waitForNonExistence(timeout: 10), "it left the page")
        undo(app, shot: "canvas-undo")
        XCTAssertTrue(renamed.waitForExistence(timeout: 10), "Undo puts it back")
        XCTAssertTrue(isThere("Knowledge/Northflow.canvas"))
    }
}
