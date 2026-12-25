import XCTest

/// The foot of a note: its sources fold one by one, a line opens at its place
/// in its note, and a linked mention goes up among the backlinks.
final class BacklinksFlowUITests: KoreFlowTestCase {
    private func button(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    func testTheFootOfANote() {
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme, "-kore.mac.backlinks.sort", "date", "-kore.mac.backlinks.ascending", "NO"])
            quickOpen(app, "Moorflow plan \(theme)")
            let header = button(app, "Incoming backlinks (3)")
            XCTAssertTrue(header.waitForExistence(timeout: 30), "the three sources are counted")
            let quote = button(app, "Splice the lines for Moorflow plan \(theme)")
            sleep(1)
            shot(app, "backlinks-\(theme)-closed")
            XCTAssertFalse(quote.exists, "closed, the header line is all there is")
            header.click()
            XCTAssertTrue(quote.waitForExistence(timeout: 10), "open, each source shows its lines")
            XCTAssertTrue(button(app, "Count the ropes in the plan").exists, "all of them")
            XCTAssertTrue(button(app, "March 4th, 2025").exists || button(app, "March 5th, 2025").exists, "a day goes by its date")
            sleep(1)
            shot(app, "backlinks-\(theme)-open")

            let source = app.buttons.matching(NSPredicate(format: "label == %@", "Ropeflow list \(theme)")).firstMatch, place = source.frame.minY
            app.buttons["Collapse Ropeflow list \(theme)"].firstMatch.click()
            XCTAssertTrue(quote.waitForNonExistence(timeout: 5), "one source folds alone")
            sleep(1)
            shot(app, "backlinks-\(theme)-one-folded")
            XCTAssertEqual(source.frame.minY, place, accuracy: 1, "its row stays under the pointer")
            XCTAssertTrue(button(app, "High water moved").exists, "the others stay open")
            header.click()
            header.click()
            sleep(1)
            XCTAssertFalse(quote.exists, "it stays folded when the section opens again")

            let link = element(app, "unlinked.link")
            XCTAssertTrue(link.waitForExistence(timeout: 10), "the letter that names the note offers a link")
            rest(on: element(app, "unlinked.row"))
            shot(app, "backlinks-\(theme)-mention")
            link.click()
            XCTAssertTrue(button(app, "Incoming backlinks (4)").waitForExistence(timeout: 15), "linked, the letter is a backlink")
            XCTAssertTrue(element(app, "unlinked.header").waitForNonExistence(timeout: 5), "and no mention is left")
            shot(app, "backlinks-\(theme)-linked")

            button(app, "High water moved").click()
            let editor = app.textViews.matching(NSPredicate(format: "value CONTAINS 'High water moved'")).firstMatch
            XCTAssertTrue(editor.waitForExistence(timeout: 15), "a line opens its note")
            sleep(1)
            shot(app, "backlinks-\(theme)-landed")
            XCTAssertLessThan(editor.frame.minY, app.windows.firstMatch.frame.minY - 200, "at that line, the last of eighty")
            app.terminate()
        }
    }
}
