import XCTest

/// The sidebar's ways in (Mario 2026-12-20): Canvases has its button in the
/// top row, and Recently deleted is a trash button beside Settings in the
/// vault footer, no longer a row above it.
final class SidebarFlowUITests: KoreFlowTestCase {
    func testCanvasesHasItsButtonInTheTopRow() {
        let app = launch()
        let button = element(app, "sidebar.nav.Layers")
        XCTAssertTrue(button.waitForExistence(timeout: 30), "the top row has Canvases")
        button.click()
        XCTAssertTrue(app.staticTexts["New canvas"].firstMatch.waitForExistence(timeout: 15), "the Canvases page opens")
        shot(app, "sidebar-canvases")
    }

    func testRecentlyDeletedIsATrashButtonInTheFooter() {
        let app = launch(["-KoreDemoVersions"])
        let trash = element(app, "sidebar.trash")
        XCTAssertTrue(trash.waitForExistence(timeout: 30), "the vault footer has the trash button")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label == 'Recently deleted' AND identifier != 'sidebar.trash'")).firstMatch.exists, "no Recently deleted row in the sidebar")
        trash.click()
        XCTAssertTrue(app.staticTexts["Recently deleted"].firstMatch.waitForExistence(timeout: 15), "the trash opens Recently deleted")
        shot(app, "sidebar-trash")
    }
}
