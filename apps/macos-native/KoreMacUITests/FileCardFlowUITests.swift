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

    private func card(_ app: XCUIApplication, _ title: String, _ kind: String = "file.card") -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: kind).matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    /// The card of a file, scrolled into view: the grid builds a card only
    /// when it is near.
    private func reveal(_ app: XCUIApplication, _ title: String, _ kind: String = "file.card") -> XCUIElement {
        let found = card(app, title, kind)
        let page = app.scrollViews.containing(NSPredicate(format: "identifier IN {'file.card', 'note.card'}")).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 15), "the folder shows its cards")
        page.scroll(byDeltaX: 0, deltaY: 6000)
        for _ in 0..<20 where !(found.exists && page.frame.insetBy(dx: -1, dy: 40).contains(CGPoint(x: found.frame.midX, y: found.frame.midY))) {
            page.scroll(byDeltaX: 0, deltaY: -240)
            usleep(300_000)
        }
        XCTAssertTrue(found.exists, "\(title) has its card")
        return found
    }

    func testEveryKindOfFileShowsItsContent() {
        let app = open("light")
        XCTAssertTrue(element(app, "note.card").waitForExistence(timeout: 15), "the folder shows its cards")
        sleep(3)
        shot(app, "file-cards-light")
        // A note's picture is found once the vault's file names are read, just
        // after launch: its card then grows by the picture's height.
        let walk = reveal(app, "Sunrise walk", "note.card")
        sleep(2)
        shot(app, "file-cards-light-note-picture")
        XCTAssertGreaterThan(walk.frame.height, 250, "the note shows its picture")
        // Pages and pictures are drawn, not only named: the title and the date
        // alone ink far fewer points than these.
        for title in ["Harbor report", "Launch slides", "Landing page", "Budget", "Sunrise"] {
            let found = reveal(app, title)
            // Quick Look and the web page draw a little later.
            sleep(title == "Landing page" ? 8 : 3)
            shot(app, "file-cards-light-\(title)")
            let points = inks(in: found)
            print("[e2e] file card \(title) \(found.frame) inks \(points)")
            // A small table is mostly paper: its screenshot tells.
            if title != "Budget" { XCTAssertGreaterThan(points, 400, "\(title) shows what is in it") }
        }
    }

    func testAPictureNamesItselfUnderThePointerAndOpens() {
        let app = open("midnight")
        for title in ["Harbor report", "Landing page", "Budget"] {
            _ = reveal(app, title)
            sleep(title == "Landing page" ? 8 : 3)
            shot(app, "file-cards-dark-\(title)")
        }
        let picture = reveal(app, "Long screenshot")
        sleep(2)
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
