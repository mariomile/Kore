import AppKit
import XCTest

/// A live page as a person meets it: found by name, let in once, read, a note
/// opened from it at its sentence, and followed when that note changes.
final class LivePageFlowUITests: KoreFlowTestCase {
    private func words(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR title CONTAINS %@ OR value CONTAINS %@", text, text, text)).firstMatch
    }

    /// Where the page says each of `texts`, read in one look: between two it
    /// may be drawing itself again, with none of them there. Nil until all are.
    private func places(_ app: XCUIApplication, of texts: [String]) -> [CGRect]? {
        guard let page = try? app.webViews.firstMatch.snapshot() else { return nil }
        func place(_ text: String, in parts: [any XCUIElementSnapshot]) -> CGRect? {
            for part in parts {
                if part.label.contains(text) || part.title.contains(text) || (part.value as? String)?.contains(text) == true { return part.frame }
                if let inside = place(text, in: part.children) { return inside }
            }
            return nil
        }
        let found = texts.compactMap { place($0, in: page.children) }
        return found.count == texts.count ? found : nil
    }

    private func isSaid(_ app: XCUIApplication, _ first: String, over second: String) -> Bool {
        places(app, of: [first, second]).map { $0[0].minY < $0[1].minY } ?? false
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
        XCTAssertTrue(words(app, "usually every week").waitForExistence(timeout: 10), "and their rhythm")
        shot(app, "live-page")

        // The button, not the line: it says the same words for VoiceOver.
        app.webViews.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR title CONTAINS %@", "asked for plan 4", "asked for plan 4")).firstMatch.click()
        let note = app.textViews.firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 15), "the sentence's note opens beside the page")
        wait("the page stays, and a row keeps all its parts in half the width") {
            places(app, of: ["usually every week", "Nadia Flow asked for plan 4"]).map { $0[0].height > 0 && $0[0].maxY <= $0[1].minY } ?? false
        }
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

    /// The page as a file: from its menu to the system's share sheet and the
    /// panel that keeps it on this Mac, and the same from the File menu.
    func testAPageIsSentAsAFile() {
        let app = launch()
        quickOpen(app, "People to get back")
        letIn(app)
        XCTAssertTrue(words(app, "Nadia Flow").waitForExistence(timeout: 20))
        sendFromMenu(app, as: "PDF")
        let save = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Save…' OR title == 'Save…' OR value == 'Save…'")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 20), "the system's share sheet, with Kore's Save…")
        sleep(1)
        shot(app, "live-page-share-sheet")
        save.click()
        let name = app.textFields.matching(NSPredicate(format: "value BEGINSWITH 'People to get back to'")).firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 15), "the panel names the file after the page")
        shot(app, "live-page-share-save")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))

        NSPasteboard.general.clearContents()
        sendFromMenu(app, as: "PDF")
        XCTAssertTrue(save.waitForExistence(timeout: 20))
        sleep(1)
        // Edit has a Copy too: this one stands in the sheet, by Save….
        let beside = save.frame, copies = frames(app, of: "Copy")
        guard let copy = copies.first(where: { $0.width > 0 && $0.intersects(beside.insetBy(dx: -100, dy: -200)) }) else {
            return XCTFail("the sheet copies the file: \(copies) by \(beside)")
        }
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: copy.midX - window.frame.minX, dy: copy.midY - window.frame.minY)).click()
        sleep(3)
        XCTAssertTrue(copied().starts(with: Data("%PDF".utf8)), "what was copied can be pasted: \(NSPasteboard.general.types ?? [])")

        app.menuBars.menuBarItems["File"].click()
        let share = app.menuBars.menuItems["Share"]
        XCTAssertTrue(share.waitForExistence(timeout: 5), "and from the keyboard, in File")
        share.hover()
        XCTAssertTrue(app.menuBars.menuItems["Web page"].waitForExistence(timeout: 5))
        shot(app, "live-page-share-file-menu")
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
    }

    /// Where `text` stands on its own, all in one look.
    private func frames(_ app: XCUIApplication, of text: String) -> [CGRect] {
        func look(_ part: any XCUIElementSnapshot) -> [CGRect] {
            (part.label == text || part.title == text || part.value as? String == text ? [part.frame] : []) + part.children.flatMap(look)
        }
        return (try? app.snapshot()).map(look) ?? []
    }

    /// The file on the clipboard, or what is in it.
    private func copied() -> Data {
        let clipboard = NSPasteboard.general
        if let data = clipboard.data(forType: .pdf) { return data }
        let files = clipboard.readObjects(forClasses: [NSURL.self]) as? [URL]
        return files?.first.flatMap { try? Data(contentsOf: $0) } ?? Data()
    }

    private func sendFromMenu(_ app: XCUIApplication, as format: String) {
        named(app, "More").click()
        let share = app.popovers.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Share' OR title BEGINSWITH 'Share'")).firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 10), "a page that stands can be sent")
        share.click()
        let item = app.menuItems[format].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "live-page-share-menu")
        item.click()
    }

    /// Asked for in the chat, opened beside it, corrected in words, put back,
    /// and found again by "Ask to change it".
    func testAPageIsMadeAndCorrectedInTheChat() {
        // No saved default: another test may have left Apple's model, which makes no pages.
        let app = launch(["-KoreDemoPages", "YES", "-chat.model", "<>"])
        menu(app, "Chat")
        let field = element(app, "chat.composer")
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.click()
        field.typeText("Show me the projects that have gone quiet\r")
        XCTAssertTrue(element(app, "chat.pageComing").waitForExistence(timeout: 10), "the card is on its way")
        shot(app, "chat-page-coming")
        let card = element(app, "chat.page")
        XCTAssertTrue(card.waitForExistence(timeout: 90), "the page is made, after its trial")
        XCTAssertTrue(words(app, "Garden").waitForExistence(timeout: 20), "and stands beside the chat, with no question first")
        XCTAssertTrue(element(app, "chat.pageChip").waitForExistence(timeout: 10), "what is asked is about it")
        let says = NSPredicate(format: "label CONTAINS 'projects' AND label CONTAINS 'up to date'")
        expectation(for: says, evaluatedWith: card)
        waitForExpectations(timeout: 15)
        shot(app, "chat-page-made")
        wait("the freshest silence first") { isSaid(app, "Garden", over: "Orbit") }

        field.click()
        field.typeText("Put the longest silence first\r")
        let undo = element(app, "chat.pageUndo")
        XCTAssertTrue(undo.waitForExistence(timeout: 90), "the correction has its Undo")
        wait("the page beside follows the correction") { isSaid(app, "Orbit", over: "Garden") }
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "chat.page").count, 1, "one page, one card")
        shot(app, "chat-page-corrected")
        undo.click()
        wait("Undo puts the page back") { isSaid(app, "Garden", over: "Orbit") && !undo.exists }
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

    /// A click on a page ticks a task and gives a status another value, in the
    /// note itself, open or not; each is taken back by its Undo and by ⌘Z.
    func testAPageChangesANoteFromAClick() {
        let note = "Knowledge/Booking flow.md", task = "Tell Leo the yearly price"
        let app = launch()
        quickOpen(app, "Project desk")
        letIn(app)
        XCTAssertTrue(words(app, "Booking flow").waitForExistence(timeout: 20))
        // It asks once on a device, and an earlier try may have answered.
        if element(app, "live-page.question").waitForExistence(timeout: 5) {
            sleep(1)
            shot(app, "live-page-question")
            named(app, "Keep it read-only").click()
            XCTAssertTrue(words(app, "It only reads your notes").waitForExistence(timeout: 10), "a page told no goes on reading")
            named(app, "More").click()
            let yes = named(app, "Let it change notes")
            XCTAssertTrue(yes.waitForExistence(timeout: 10), "and its menu holds the way back")
            yes.click()
        }
        let tick = app.webViews.checkBoxes.matching(NSPredicate(format: "label CONTAINS %@ OR title CONTAINS %@", task, task)).firstMatch
        XCTAssertTrue(tick.waitForExistence(timeout: 10), "let in, it draws what can be clicked")

        tick.click()
        XCTAssertTrue(waitForFile(note) { $0.contains("- [x] \(task)") }.contains("- [x] \(task)"), "the task is done in its note")
        let undo = element(app, "notice.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        shot(app, "live-page-ticked")
        undo.click()
        XCTAssertTrue(waitForFile(note) { $0.contains("- [ ] \(task)") }.contains("- [ ] \(task)"), "Undo opens it again")

        let status = app.webViews.buttons.matching(NSPredicate(format: "label CONTAINS 'Status of Booking flow' OR title CONTAINS 'Status of Booking flow'")).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        pick(app, "Planning", from: status)
        XCTAssertTrue(waitForFile(note) { $0.contains("status: Planning") }.contains("status: Planning"), "the value picked from Kore's menu is in the note")
        XCTAssertTrue(words(app, "Status of Booking flow: Planning").waitForExistence(timeout: 10), "its row stays, with the new value")
        shot(app, "live-page-status")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(waitForFile(note) { $0.contains("status: Active") }.contains("status: Active"), "⌘Z puts it back")

        // The note open beside the page, with words not saved yet.
        app.webViews.buttons.matching(NSPredicate(format: "label == 'Booking flow' OR title == 'Booking flow'")).firstMatch.click()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15))
        sleep(1)
        // In its first sentence: words in the title would move the page's
        // rows, and one more line down is the task.
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeText("Quietly ")
        XCTAssertTrue(tick.waitForExistence(timeout: 10))
        tick.click()
        let both = waitForFile(note) { $0.contains("- [x] \(task)") && $0.contains("Quietly ") }.replacingOccurrences(of: "\n", with: "⏎")
        XCTAssertTrue(both.contains("Quietly "), "the words are not lost: \(both); in the editor: \(((editor.value as? String) ?? "").replacingOccurrences(of: "\n", with: "⏎"))")
        XCTAssertTrue(both.contains("- [x] \(task)"), "nor the tick: \(both); on the page: \(tick.debugDescription)")
        wait("the editor shows the tick") { ((editor.value as? String) ?? "").contains("Quietly") }
        sleep(1)
        shot(app, "live-page-beside-acted")
    }

    private func wait(_ what: String, _ isTrue: () -> Bool) {
        let end = Date(timeIntervalSinceNow: 20)
        while Date() < end { if isTrue() { return }; usleep(300_000) }
        XCTFail(what)
    }

    /// For its pictures: a page, its menu, one that can change notes, and the
    /// chat that makes one.
    func testPagesInDark() {
        let app = launch(["-kore.mac.theme", "dark", "-KoreDemoPages", "YES", "-chat.model", "<>"])
        quickOpen(app, "People to get back")
        letIn(app)
        XCTAssertTrue(words(app, "Nadia Flow").waitForExistence(timeout: 20))
        sleep(1)
        shot(app, "live-page-dark")
        named(app, "More").click()
        XCTAssertTrue(named(app, "Pin").waitForExistence(timeout: 10))
        shot(app, "live-page-menu-dark")
        app.typeKey(.escape, modifierFlags: [])

        quickOpen(app, "Project desk")
        letIn(app)
        XCTAssertTrue(words(app, "Booking flow").waitForExistence(timeout: 20))
        sleep(1)
        shot(app, "live-page-desk-dark")

        menu(app, "Chat")
        let field = element(app, "chat.composer")
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.click()
        field.typeText("Show me the projects that have gone quiet\r")
        XCTAssertTrue(element(app, "chat.page").waitForExistence(timeout: 90))
        XCTAssertTrue(words(app, "Garden").waitForExistence(timeout: 20))
        sleep(1)
        shot(app, "chat-page-made-dark")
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
