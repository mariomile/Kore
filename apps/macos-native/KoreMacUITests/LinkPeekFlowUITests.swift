import XCTest

/// Resting the pointer on a `[[link]]` floats the note it names beside it,
/// each time (Mario 2026-12-28: "a volte esce, altre volte no").
final class LinkPeekFlowUITests: KoreFlowTestCase {
    func testALinksCardShowsEachTimeThePointerRestsOnIt() {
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
        let words = editor.frame
        var link: XCUICoordinate?
        let left = editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
        sweep: for y in stride(from: 60 as CGFloat, to: min(420, words.height), by: 9) {
            for x in [-300, -200] as [CGFloat] {
                let place = left.withOffset(CGVector(dx: x, dy: y))
                place.hover()
                if card.waitForExistence(timeout: 0.8) { link = place; break sweep }
            }
        }
        guard let link else { shot(app, "link-peek-none"); return XCTFail("a link shows its note's card") }
        shot(app, "link-peek")
        let away = link.withOffset(CGVector(dx: 0, dy: 220))
        for round in 2...5 {
            away.hover()
            wait(for: [expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: card)], timeout: 5)
            link.hover()
            XCTAssertTrue(card.waitForExistence(timeout: 3), "the card is back, time \(round)")
        }
        // The card is up, and the link under the pointer still opens its note.
        link.click()
        wait(for: [expectation(for: NSPredicate(format: "value CONTAINS 'The hovered note.'"), evaluatedWith: app.textViews.firstMatch)], timeout: 10)
    }
}
