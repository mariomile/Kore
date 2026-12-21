import XCTest

/// A folder page counts each subfolder's notes, its own subfolders'
/// included, in the list and on the folder cards (Astra report 05).
final class FolderFlowUITests: KoreFlowTestCase {
    func testSubfoldersCountEveryNoteBelowThem() {
        let app = launch()
        let folder = app.buttons["Folder flow"].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 30), "the sidebar lists the seeded folder")
        folder.click()
        XCTAssertTrue(app.buttons["Inner, 2 notes"].firstMatch.waitForExistence(timeout: 10), "the row counts the note in Inner/Deep too")
        let cards = app.buttons["Cards"].firstMatch
        XCTAssertTrue(cards.waitForExistence(timeout: 5), "the page has its layout toggle")
        cards.click()
        XCTAssertTrue(app.buttons["Inner, 1 folder · 2 notes"].firstMatch.waitForExistence(timeout: 10), "the card says what the folder holds")
        shot(app, "folder-cards")
        app.buttons["List"].firstMatch.click()
    }
}
