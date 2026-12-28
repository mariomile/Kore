import XCTest

/// What a person does by hand to a live page and a canvas on the Mac: found on
/// its page, another name, the trash, and back with Undo.
final class FileChangesFlowUITests: KoreFlowTestCase {
    private func isThere(_ path: String) -> Bool { FileManager.default.fileExists(atPath: flowRoot().appending(path: path).path) }

    private func seed(_ text: String, at path: String) throws {
        let file = flowRoot().appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
    }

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

    func testALivePageIsFoundRenamedTrashedAndPutBack() throws {
        let file = "Pages/Quietflow.html"
        try seed(#"<!doctype html><meta name="kore:page" content='{"name":"Quietflow","reads":{"types":["project"]}}'><h1>Quietflow</h1>"#, at: file)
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

    func testACanvasIsRenamedAndTrashedAndItsLinksFollow() throws {
        try seed(#"{"nodes":[{"id":"1","type":"text","text":"Moor here","x":0,"y":0,"width":240,"height":80}],"edges":[]}"#, at: "Maps/Quayflow.canvas")
        try seed("# Quayflow plan\n\nSee [[Maps/Quayflow.canvas]].\n", at: "Knowledge/Quayflow plan.md")
        addTeardownBlock { [root = flowRoot()] in try? FileManager.default.removeItem(at: root.appending(path: "Maps/Northflow.canvas")) }
        let app = launch()
        quickOpen(app, "Canvases")
        menu(app, of: card(app, "canvases.canvas", "Quayflow"), "Rename…", shot: "canvas-menu")
        answerDialog(app, "Northflow")
        let renamed = card(app, "canvases.canvas", "Northflow")
        XCTAssertTrue(renamed.waitForExistence(timeout: 10), "the board has its new name")
        XCTAssertTrue(comesTrue { self.noteText("Knowledge/Quayflow plan.md").contains("[[Maps/Northflow.canvas]]") }, "the note that links to it follows")

        menu(app, of: renamed, "Move to Trash")
        XCTAssertTrue(renamed.waitForNonExistence(timeout: 10), "it left the page")
        undo(app, shot: "canvas-undo")
        XCTAssertTrue(renamed.waitForExistence(timeout: 10), "Undo puts it back")
        XCTAssertTrue(isThere("Maps/Northflow.canvas"))
    }
}
