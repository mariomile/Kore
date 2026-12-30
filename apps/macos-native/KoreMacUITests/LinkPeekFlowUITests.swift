import XCTest

/// Resting the pointer on a `[[link]]` floats the note it names beside it,
/// each time, not only the first.
final class LinkPeekFlowUITests: KoreFlowTestCase {
    /// "Hover flow" open with the pointer on its link, whose card is up; `away`
    /// is the empty page under its words.
    private struct Hovered {
        let app: XCUIApplication
        let editor, card: XCUIElement
        let link, away: XCUICoordinate
    }

    private func hoverTheLink() throws -> Hovered {
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "Hover flow")
        let editor = app.textViews.firstMatch
        wait(for: [expectation(for: NSPredicate(format: "value CONTAINS 'Hoverflow words'"), evaluatedWith: editor)], timeout: 10)
        sleep(1)
        // The card is a button: its words are in its label.
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'The hovered note.' OR value CONTAINS 'The hovered note.'")).firstMatch
        // A link is drawn text without an element of its own: sweep down the
        // start of the lines until its card shows.
        var link: XCUICoordinate?
        let middle = editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
        sweep: for y in stride(from: 60 as CGFloat, to: min(420, editor.frame.height), by: 9) {
            for x in [-300, -200] as [CGFloat] {
                let place = middle.withOffset(CGVector(dx: x, dy: y))
                place.hover()
                if card.waitForExistence(timeout: 0.8) { link = place; break sweep }
            }
        }
        shot(app, "link-peek")
        let found = try XCTUnwrap(link, "a link shows its note's card")
        return Hovered(app: app, editor: editor, card: card, link: found, away: found.withOffset(CGVector(dx: 0, dy: 220)))
    }

    func testALinksCardShowsEachTimeThePointerRestsOnIt() throws {
        let page = try hoverTheLink()
        for round in 2...5 {
            page.away.hover()
            wait(for: [expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: page.card)], timeout: 5)
            page.link.hover()
            XCTAssertTrue(page.card.waitForExistence(timeout: 3), "the card is back, time \(round)")
        }
        // The card is up, and the link under the pointer still opens its note.
        page.link.click()
        wait(for: [expectation(for: NSPredicate(format: "value CONTAINS 'The hovered note.'"), evaluatedWith: page.app.textViews.firstMatch)], timeout: 10)
    }

    /// The card comes up under a resting pointer: a key pressed then is meant for the note.
    func testTheKeysStayInTheNoteWhileACardIsUp() throws {
        let page = try hoverTheLink()
        page.away.click()
        page.link.hover()
        XCTAssertTrue(page.card.waitForExistence(timeout: 3), "the card is up")
        shot(page.app, "link-peek-keys")
        page.app.typeText("zq")
        wait(for: [expectation(for: NSPredicate(format: "value CONTAINS 'zq'"), evaluatedWith: page.editor)], timeout: 5)
    }
}
