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

    /// The daily folder lists its days: a click opens the day, and its menu
    /// offers no Rename, Move To or Move to Trash.
    func testTheDailyFolderListsItsDays() {
        let app = launch(["-kore.mac.notesLayout", "list"])
        let folder = app.descendants(matching: .any)["sidebar.folder.daily"].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 30), "the sidebar lists the daily folder")
        folder.click()
        let day = app.buttons["Tuesday, February 3"].firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 10), "the folder lists its days")
        shot(app, "daily-folder")
        day.rightClick()
        XCTAssertTrue(app.menuItems["Copy link"].firstMatch.waitForExistence(timeout: 5), "the day's menu")
        for title in ["Rename…", "Move to", "Move to Trash"] {
            XCTAssertFalse(app.menuItems[title].exists, "\(title) is not for a day")
        }
        shot(app, "daily-folder-menu")
        app.typeKey(.escape, modifierFlags: [])
        day.click()
        XCTAssertTrue(named(app, "Feb 3").waitForExistence(timeout: 10), "the row opens the day")
        shot(app, "daily-folder-day")
    }
}
