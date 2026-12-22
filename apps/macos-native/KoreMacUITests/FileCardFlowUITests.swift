import XCTest

/// The cards of a folder that holds one of every kind of file (ci/seed-flows.py,
/// "Card flow"): each shows what is in it, light and dark.
final class FileCardFlowUITests: KoreFlowTestCase {
    private func open(_ theme: String) -> XCUIApplication {
        let app = launch(["-kore.mac.notesLayout", "cards", "-kore.mac.theme", theme])
        let folder = element(app, "sidebar.folder.Card flow")
        XCTAssertTrue(folder.waitForExistence(timeout: 30), "the sidebar lists the seeded folder")
        folder.click()
        return app
    }

    private func card(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "file.card").matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    func testEveryKindOfFileShowsItsContent() {
        let app = open("light")
        let report = card(app, "Harbor report")
        XCTAssertTrue(report.waitForExistence(timeout: 15), "the PDF has its card")
        // Quick Look draws the web page and the video a little later.
        sleep(4)
        shot(app, "file-cards-light")
        // Pages and pictures are drawn, not only named: the title and the date
        // alone ink far fewer points than these.
        for title in ["Harbor report", "Launch slides", "Landing page", "Sunrise"] {
            let found = card(app, title)
            XCTAssertTrue(found.waitForExistence(timeout: 5), "\(title) has its card")
            let points = inks(in: found)
            print("[e2e] file card \(title) \(found.frame) inks \(points)")
            XCTAssertGreaterThan(points, 400, "\(title) shows what is in it")
        }
        app.scrollViews.containing(.any, identifier: "file.card").firstMatch.scroll(byDeltaX: 0, deltaY: -900)
        sleep(2)
        shot(app, "file-cards-light-below")
    }

    func testAPictureNamesItselfUnderThePointerAndOpens() {
        let app = open("midnight")
        let picture = card(app, "Long screenshot")
        XCTAssertTrue(picture.waitForExistence(timeout: 15), "the picture has its card")
        sleep(4)
        shot(app, "file-cards-dark")
        picture.hover()
        sleep(1)
        shot(app, "file-card-hover")
        picture.rightClick()
        XCTAssertTrue(app.menuItems["Move to Trash"].firstMatch.waitForExistence(timeout: 5), "a file has its own menu")
        XCTAssertFalse(app.menuItems["Pin"].exists, "and none of a note's actions")
        app.typeKey(.escape, modifierFlags: [])
        picture.click()
        XCTAssertTrue(picture.waitForNonExistence(timeout: 10), "a click opens it")
        shot(app, "file-card-opened")
    }
}
