import XCTest

/// A collection embedded in a note (Tauri's embedded-collection.tsx) on the
/// real app: its Layout menu turns the table into a board, written into the
/// fence; Remove view from note takes the fence out; Undo puts each back.
final class EmbedFlowUITests: KoreFlowTestCase {
    func testAnEmbeddedCollectionChangesLayoutAndLeavesTheNote() {
        // Project Atlas holds ```collection tag: project``` (macos-native-proto.yml).
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        app.typeKey("o", modifierFlags: .command)
        let search = app.textFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10), "Quick Open shows")
        app.typeText("Project Atlas")
        sleep(1)
        app.typeKey(.return, modifierFlags: [])

        let editor = app.textViews.firstMatch
        let layout = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Layout'")).firstMatch
        XCTAssertTrue(layout.waitForExistence(timeout: 20), "the embed shows its Layout menu")
        shot(app, "embed-table")
        layout.click()
        let board = app.menuItems["Board"]
        XCTAssertTrue(board.waitForExistence(timeout: 5), "Board is offered: the type has a status")
        board.click()
        let written = NSPredicate(format: "value CONTAINS 'view: board'")
        wait(for: [expectation(for: written, evaluatedWith: editor)], timeout: 10)
        XCTAssertTrue(app.staticTexts["Planning"].waitForExistence(timeout: 10), "the board shows its lanes")
        shot(app, "embed-board")

        app.typeKey("z", modifierFlags: .command)
        wait(for: [expectation(for: NSPredicate(format: "NOT (value CONTAINS 'view: board')"), evaluatedWith: editor)], timeout: 10)

        let remove = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Remove view from note'")).firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "the embed offers Remove view from note")
        remove.click()
        wait(for: [expectation(for: NSPredicate(format: "NOT (value CONTAINS '```collection')"), evaluatedWith: editor)], timeout: 10)
        shot(app, "embed-removed")
        app.typeKey("z", modifierFlags: .command)
        wait(for: [expectation(for: NSPredicate(format: "value CONTAINS '```collection'"), evaluatedWith: editor)], timeout: 10)
    }
}
