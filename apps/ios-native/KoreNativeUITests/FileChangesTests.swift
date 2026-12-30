import XCTest

/// What a person does by hand to what is no note, on the iPhone: a live page,
/// a canvas, a photo and a personality get another name or place, go to the
/// trash, and come back with Undo.
final class FileChangesTests: KoreFlowTestCase {
    override var vaultName: String { "file-changes" }

    private static let page = #"<!doctype html><meta name="kore:page" content='{"name":"Quiet harbours","reads":{"types":["project"]}}'><h1>Quiet harbours</h1>"#
    private static let photo = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="

    private func isThere(_ path: String) -> Bool { FileManager.default.fileExists(atPath: vault.appendingPathComponent(path).path) }

    /// Holds `item` and picks `command` from its menu.
    private func hold(_ item: XCUIElement, _ command: String, shot tag: String? = nil) {
        XCTAssertTrue(item.waitForExistence(timeout: 10), "\(item) is there")
        item.press(forDuration: 1)
        let choice = app.buttons[command].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "its menu has \(command)")
        if let tag { shot(tag) }
        choice.tap()
    }

    private func answer(_ name: String, shot tag: String) {
        let field = app.textFields["ask-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "a sheet asks for the name")
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: (field.value as? String ?? "").count) + name)
        shot(tag)
        field.typeText("\n")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the sheet closes")
    }

    /// The sheet's own button: the menu that asked for it is gone by then.
    private func confirmTrash(saying words: String? = nil, shot tag: String) {
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "a sheet asks first")
        if let words { XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.exists, "it says “\(words)”") }
        shot(tag)
        app.buttons["Move to Trash"].firstMatch.tap()
    }

    private func undo(shot tag: String) {
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "a line offers Undo")
        shot(tag)
        undo.tap()
    }

    private func pageCard(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "live-pages.page").matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    func testALivePageIsFoundRenamedTrashedAndPutBack() throws {
        try write(Self.page, to: "Pages/quiet.html")
        launch(theme: scheme)
        app.buttons["Notes"].firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Live pages'")).firstMatch
        tap(row)
        hold(pageCard("Quiet harbours"), "Rename…", shot: "live-pages-menu")
        answer("Harbours asleep", shot: "live-pages-rename")
        XCTAssertTrue(pageCard("Harbours asleep").waitForExistence(timeout: 8), "the list has the new name")
        wait("the name is in the page's file") { read("Pages/quiet.html")?.contains(#""name":"Harbours asleep""#) == true }
        XCTAssertTrue(read("Pages/quiet.html")?.contains("<h1>Quiet harbours</h1>") == true, "the page itself is as it was")

        hold(pageCard("Harbours asleep"), "Move to Trash")
        confirmTrash(shot: "live-pages-trash")
        wait("the file left its folder") { !isThere("Pages/quiet.html") }
        undo(shot: "live-pages-undo")
        XCTAssertTrue(pageCard("Harbours asleep").waitForExistence(timeout: 8), "Undo puts it back")
        XCTAssertTrue(isThere("Pages/quiet.html"))
    }

    func testACanvasIsRenamedAndTrashedFromItsOwnMenu() throws {
        try write(#"{"nodes":[{"id":"1","type":"text","text":"Moor here","x":0,"y":0,"width":240,"height":80}],"edges":[]}"#, to: "Maps/Quay.canvas")
        try write("# Plan\n\nSee [[Maps/Quay.canvas]].\n", to: "Plan.md")
        launch(theme: scheme)
        app.buttons["Notes"].firstMatch.tap()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Canvases'")).firstMatch)
        hold(app.buttons["Quay"].firstMatch, "Rename…", shot: "canvas-menu")
        answer("North quay", shot: "canvas-rename")
        let board = app.buttons["North quay"].firstMatch
        XCTAssertTrue(board.waitForExistence(timeout: 8), "the card has the new name")
        wait("the note's link follows") { read("Plan.md")?.contains("[[Maps/North quay.canvas]]") == true }

        board.tap()
        let more = app.buttons["Canvas actions"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 8), "an open canvas has its •••")
        more.tap()
        app.buttons["Move to Trash"].firstMatch.tap()
        confirmTrash(saying: "It shows in 1 note.", shot: "canvas-trash")
        wait("the file left its folder") { !isThere("Maps/North quay.canvas") }
        undo(shot: "canvas-undo")
        XCTAssertTrue(board.waitForExistence(timeout: 8), "back on the list, with the canvas in it")
    }

    func testAPhotoMovesAndGoesToTheTrash() throws {
        try FileManager.default.createDirectory(at: vault.appendingPathComponent("Trip"), withIntermediateDirectories: true)
        try XCTUnwrap(Data(base64Encoded: Self.photo)).write(to: vault.appendingPathComponent("Trip/pier.png"))
        try write("# Walk\n\n![[Trip/pier.png]]\n", to: "Trip/Walk.md")
        try write("# Shelf\n", to: "Album/Shelf.md")
        launch(["-kore.allNotes.layout", "grid"], theme: scheme)
        app.buttons["Notes"].firstMatch.tap()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch)
        tap(app.buttons["Folders"].firstMatch)
        tap(app.staticTexts["Trip"].firstMatch)
        let photo = app.buttons.matching(identifier: "file.card").matching(NSPredicate(format: "label CONTAINS 'pier'")).firstMatch
        hold(photo, "Move to…", shot: "photo-menu")
        let album = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Album'")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 5), "the folders to pick from")
        shot("photo-move")
        album.tap()
        wait("the photo is in the other folder") { isThere("Album/pier.png") && !isThere("Trip/pier.png") }
        wait("the note's picture follows") { read("Trip/Walk.md")?.contains("![[Album/pier.png]]") == true }
        undo(shot: "photo-moved")
        wait("Undo brings it back") { isThere("Trip/pier.png") && read("Trip/Walk.md")?.contains("![[Trip/pier.png]]") == true }

        hold(photo, "Move to Trash")
        confirmTrash(saying: "It shows in 1 note.", shot: "photo-trash")
        wait("the photo left its folder") { !isThere("Trip/pier.png") }
        undo(shot: "photo-undo")
        wait("and is back") { isThere("Trip/pier.png") }
    }

    func testAPersonalityNamesItsMacModelAndComesBackFromTheTrash() throws {
        try write("---\nprovider: claude-cli\n---\n\n# Quill\n\nYou write.\n", to: "agents/quill/soul.md")
        try write("# Quill\n", to: "agents/quill/memory.md")
        launch(theme: scheme)
        try openSettings("AI in Kore")
        let row = app.buttons["personality-quill"]
        app.reveal(row)
        XCTAssertTrue(row.label.contains("On your Mac: Claude Code"), row.label)
        hold(row, "Move to Trash", shot: "personality-menu")
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "it left the list")
        XCTAssertFalse(isThere("agents/quill"), "with its whole folder")
        undo(shot: "personality-undo")
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Undo puts it back")
        XCTAssertTrue(isThere("agents/quill/soul.md") && isThere("agents/quill/memory.md"))
    }
}
