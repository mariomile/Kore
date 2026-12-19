import XCTest

/// The sidebar's Folders shelf filter (sidebar-folders.tsx): the magnifier
/// opens a field that takes the keyboard at once, a query keeps only the
/// matching branches with their parents open, Esc clears it.
final class SidebarFlowUITests: KoreFlowTestCase {
    func testTheFoldersFilterKeepsMatchesAndEscClearsIt() {
        let app = launch()
        let projects = app.buttons["Projects"].firstMatch
        XCTAssertTrue(projects.waitForExistence(timeout: 30), "the sidebar lists the Projects folder")
        // The magnifier shows on hover, as on Tauri.
        app.buttons["Folders"].firstMatch.hover()
        let search = element(app, "shelf.search.Folders")
        XCTAssertTrue(search.waitForExistence(timeout: 5), "the Folders shelf has its search")
        search.click()
        let field = app.textFields["Filter folders"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the filter field opens")
        sleep(1)
        // Typed to the window, as a person would: fails if the field has no focus.
        app.typeText("episod")
        XCTAssertTrue(app.buttons["episodes"].firstMatch.waitForExistence(timeout: 5), "a match deep in the tree shows, its parents open")
        XCTAssertTrue(projects.waitForNonExistence(timeout: 5), "a folder that doesn't match goes")
        shot(app, "folder-filter")
        app.typeText("zzz")
        XCTAssertTrue(app.staticTexts["No folder matches"].firstMatch.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(projects.waitForExistence(timeout: 5), "Esc clears the filter and every folder is back")
    }
}
