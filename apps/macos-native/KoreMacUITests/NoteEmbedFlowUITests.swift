import XCTest

/// A `![[Note]]` on its own line on the real app: the embedded note is drawn
/// in place, between the paragraphs around it (the iPhone's look), never in
/// a list under the editor. A click on the card shows the line as typed over
/// the card; the caret leaving hides it again; the open button opens the note.
final class NoteEmbedFlowUITests: KoreFlowTestCase {
    func testAnEmbedLineDrawsTheNoteInPlace() {
        // CI seeds "Note embed flow" embedding "Embedded flow card" (macos-native-proto.yml).
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "Note embed flow")

        let editor = app.textViews.firstMatch
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Embed Embedded flow card'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20), "the embed is drawn")
        XCTAssertTrue(app.staticTexts["Leads design on the launch. Likes short meetings."].waitForExistence(timeout: 10), "the card reads the note's text")
        sleep(1)
        shot(app, "note-embed")

        // In place: under the line before it, over the line after it.
        let lineRect = editor.frame
        print("[e2e] note embed card \(card.frame) in editor \(lineRect)")
        XCTAssertGreaterThan(card.frame.minY, lineRect.minY + 40, "the card sits in the text, under the title")
        XCTAssertLessThan(card.frame.maxY, lineRect.minY + 600, "not pushed to the page's foot")

        // A click on the card's head shows the line as typed: the card moves
        // down under that line, and comes back up once the caret leaves.
        let top = card.frame.minY
        card.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 160, dy: 20)).click()
        let under = expectation(for: NSPredicate { _, _ in card.frame.minY > top + 10 }, evaluatedWith: card)
        wait(for: [under], timeout: 10)
        sleep(1)
        shot(app, "note-embed-caret")

        app.typeKey(.upArrow, modifierFlags: .command)
        let back = expectation(for: NSPredicate { _, _ in abs(card.frame.minY - top) < 2 }, evaluatedWith: card)
        wait(for: [back], timeout: 10)

        // The open button opens the embedded note.
        let open = app.buttons["Open Embedded flow card"]
        XCTAssertTrue(open.waitForExistence(timeout: 5), "the card has its open button")
        open.click()
        let opened = NSPredicate(format: "value CONTAINS 'Leads design on the launch'")
        wait(for: [expectation(for: opened, evaluatedWith: app.textViews.firstMatch)], timeout: 10)
    }

    /// The same note embedded twice is two cards, each on its own line, and
    /// a card's menu acts on that card.
    func testTheSameNoteTwiceIsTwoCards() {
        // CI seeds "Note embed twice" (macos-native-proto.yml).
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "Note embed twice")
        let cards = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Embed Embedded flow card'"))
        wait(for: [expectation(for: NSPredicate { _, _ in cards.count == 2 }, evaluatedWith: app)], timeout: 20)
        sleep(1)
        shot(app, "note-embed-twice")
        let both = cards.allElementsBoundByIndex.sorted { $0.frame.minY < $1.frame.minY }
        XCTAssertGreaterThan(both[1].frame.minY, both[0].frame.maxY, "one under the other")

        both[1].coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 160, dy: 20)).rightClick()
        let remove = app.menuItems["Remove from note"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.click()
        let kept = NSPredicate { editor, _ in
            let text = (editor as? XCUIElement)?.value as? String ?? ""
            return text.contains("![[Embedded flow card]]\n\nBetween") && !text.contains("Between the two.\n\n![[")
        }
        wait(for: [expectation(for: kept, evaluatedWith: app.textViews.firstMatch)], timeout: 10)
    }

    /// The dark theme: the card on the dark surface (a shot to compare with the light one).
    func testANoteEmbedInTheDarkTheme() {
        let app = launch(["-kore.mac.theme", "dark"])
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "Note embed flow")
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Embed Embedded flow card'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20), "the embed is drawn")
        sleep(1)
        shot(app, "note-embed-dark")
    }
}
