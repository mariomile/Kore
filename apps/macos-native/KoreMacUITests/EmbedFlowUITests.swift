import XCTest

/// A collection embedded in a note (Tauri's embedded-collection.tsx) on the
/// real app: its Layout menu turns the table into a board, written into the
/// fence; Remove view from note takes the fence out; Undo puts each back.
final class EmbedFlowUITests: KoreFlowTestCase {
    func testAnEmbeddedCollectionChangesLayoutAndLeavesTheNote() {
        // CI seeds "Embed flow": ```collection tag: project``` at its top (macos-native-proto.yml).
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "Embed flow")

        let editor = app.textViews.firstMatch
        let layout = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Layout'")).firstMatch
        let found = layout.waitForExistence(timeout: 20)
        shot(app, "embed-table")
        if !found { print("[e2e] embed tree: " + app.windows.firstMatch.debugDescription.split(separator: "\n").filter { $0.contains("embed") || $0.contains("Layout") || $0.contains("Project Atlas") }.prefix(20).joined(separator: " | ")) }
        XCTAssertTrue(found, "the embed shows its Layout menu")
        layout.click()
        let board = app.menuItems["Board"]
        XCTAssertTrue(board.waitForExistence(timeout: 5), "Board is offered: the type has a status")
        board.click()
        let written = NSPredicate(format: "value CONTAINS 'view: board'")
        wait(for: [expectation(for: written, evaluatedWith: editor)], timeout: 10)
        XCTAssertTrue(app.staticTexts["Planning"].waitForExistence(timeout: 10), "the board shows its lanes")
        shot(app, "embed-board")

        undo(app)
        wait(for: [expectation(for: NSPredicate(format: "NOT (value CONTAINS 'view: board')"), evaluatedWith: editor)], timeout: 10)

        let remove = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Remove view from note'")).firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "the embed offers Remove view from note")
        remove.click()
        wait(for: [expectation(for: NSPredicate(format: "NOT (value CONTAINS '```collection')"), evaluatedWith: editor)], timeout: 10)
        shot(app, "embed-removed")
        undo(app)
        wait(for: [expectation(for: NSPredicate(format: "value CONTAINS '```collection'"), evaluatedWith: editor)], timeout: 10)
    }

    /// Edit > Undo, clicked: a typed ⌘Z doesn't reach the menus on the runner.
    private func undo(_ app: XCUIApplication) {
        let item = app.menuBars.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Undo'")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Edit has Undo")
        item.click()
    }
}
