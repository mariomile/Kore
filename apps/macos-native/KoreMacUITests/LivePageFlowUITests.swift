import XCTest

/// A live page as a person meets it: found by name, let in once, read, a note
/// opened from it at its sentence, and followed when that note changes.
final class LivePageFlowUITests: KoreFlowTestCase {
    private func words(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR title CONTAINS %@ OR value CONTAINS %@", text, text, text)).firstMatch
    }

    /// The page asks once on a device, and an earlier test may have answered.
    private func letIn(_ app: XCUIApplication) {
        let yes = named(app, "Allow")
        if yes.waitForExistence(timeout: 10) { shot(app, "live-page-consent"); yes.click() }
    }

    func testAPageReadsOpensANoteBesideItselfAndFollowsIt() {
        let app = launch()
        quickOpen(app, "People to get back")
        letIn(app)
        let said = words(app, "Nadia Flow asked for plan 4")
        XCTAssertTrue(said.waitForExistence(timeout: 20), "the page shows who went quiet, and their last words")
        XCTAssertTrue(words(app, "usually every week").exists, "and their rhythm")
        shot(app, "live-page")

        // The button, not the line: it says the same words for VoiceOver.
        app.webViews.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR title CONTAINS %@", "asked for plan 4", "asked for plan 4")).firstMatch.click()
        let note = app.textViews.firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 15), "the sentence's note opens beside the page")
        XCTAssertTrue(said.exists, "the page stays")
        let rhythm = words(app, "usually every week").frame
        XCTAssertTrue(rhythm.height > 0 && rhythm.maxY <= said.frame.minY, "a row keeps all its parts in half the width: \(rhythm) over \(said.frame)")
        XCTAssertTrue(((note.value as? String) ?? "").contains("Flow call 4") || app.staticTexts["Flow call 4"].exists, "it is the note the words are in")
        sleep(2)
        shot(app, "live-page-beside")

        // The caret waits at the sentence: what is typed lands in it.
        app.typeText("Quietly ")
        XCTAssertTrue(words(app, "Quietly Nadia Flow asked for plan 4").waitForExistence(timeout: 20), "the page follows the note")
        shot(app, "live-page-follows")
    }

    func testAPageHasItsMenuAndItsPin() {
        let app = launch()
        quickOpen(app, "People to get back")
        letIn(app)
        XCTAssertTrue(words(app, "Nadia Flow").waitForExistence(timeout: 20))
        named(app, "More").click()
        // A row says its hint too: "Ask to change it, opens right".
        let ask = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ OR title BEGINSWITH %@", "Ask to change it", "Ask to change it")).firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 10), "a page is changed by asking")
        XCTAssertTrue(app.popovers.staticTexts.matching(NSPredicate(format: "value CONTAINS 'person and meeting notes, daily notes' OR label CONTAINS 'person and meeting notes, daily notes'")).firstMatch.exists, "the menu says what it reads")
        shot(app, "live-page-menu")
        named(app, "Pin").click()
        sleep(1)
        shot(app, "live-page-pinned")
        named(app, "More").click()
        let unpin = named(app, "Un-pin")
        XCTAssertTrue(unpin.waitForExistence(timeout: 10), "it is pinned")
        unpin.click()
    }

    /// Asked for in the chat, opened beside it, corrected in words, put back,
    /// and found again by "Ask to change it".
    func testAPageIsMadeAndCorrectedInTheChat() {
        let app = launch(["-KoreDemoPages", "YES"])
        menu(app, "Chat")
        let field = element(app, "chat.composer")
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.click()
        field.typeText("Show me the projects that have gone quiet\r")
        XCTAssertTrue(element(app, "chat.pageComing").waitForExistence(timeout: 10), "the card is on its way")
        shot(app, "chat-page-coming")
        let card = element(app, "chat.page")
        XCTAssertTrue(card.waitForExistence(timeout: 30), "the page is made, after its trial")
        XCTAssertTrue(words(app, "Garden").waitForExistence(timeout: 20), "and stands beside the chat, with no question first")
        XCTAssertTrue(element(app, "chat.pageChip").waitForExistence(timeout: 10), "what is asked is about it")
        let says = NSPredicate(format: "label CONTAINS 'projects' AND label CONTAINS 'up to date'")
        expectation(for: says, evaluatedWith: card)
        waitForExpectations(timeout: 15)
        shot(app, "chat-page-made")
        XCTAssertLessThan(words(app, "Garden").frame.minY, words(app, "Orbit").frame.minY, "the freshest silence first")

        field.click()
        field.typeText("Put the longest silence first\r")
        let undo = element(app, "chat.pageUndo")
        XCTAssertTrue(undo.waitForExistence(timeout: 30), "the correction has its Undo")
        func isLongestFirst() -> Bool { words(app, "Orbit").frame.minY < words(app, "Garden").frame.minY }
        wait("the page beside follows the correction") { isLongestFirst() }
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "chat.page").count, 1, "one page, one card")
        shot(app, "chat-page-corrected")
        undo.click()
        wait("Undo puts the page back") { !isLongestFirst() && !undo.exists }
        shot(app, "chat-page-undone")

        // From the page, in a new chat's place: back in its conversation.
        quickOpen(app, "Quiet projects")
        XCTAssertTrue(words(app, "Garden").waitForExistence(timeout: 20))
        named(app, "More").firstMatch.click()
        let ask = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ OR title BEGINSWITH %@", "Ask to change it", "Ask to change it")).firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 10))
        ask.click()
        XCTAssertTrue(element(app, "chat.page").waitForExistence(timeout: 15), "the conversation it came from")
        shot(app, "chat-page-ask-again")
    }

    private func wait(_ what: String, _ isTrue: () -> Bool) {
        let end = Date(timeIntervalSinceNow: 20)
        while !isTrue(), Date() < end { usleep(300_000) }
        XCTAssertTrue(isTrue(), what)
    }

    func testAPageThatFailsKeepsWhatItDrewAndSaysWhatToDo() {
        let app = launch()
        quickOpen(app, "Failing page")
        letIn(app)
        XCTAssertTrue(named(app, "Ask to fix it").waitForExistence(timeout: 20), "its error is on screen, with the way out")
        // The error comes before the page's first drawing.
        XCTAssertTrue(words(app, "Half a page").waitForExistence(timeout: 15), "over what it managed to draw")
        shot(app, "live-page-problem")
    }
}
