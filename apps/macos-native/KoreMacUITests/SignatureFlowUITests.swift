import XCTest

/// The Mac's signature interactions on the real app (Mario 2026-12-20,
/// Native UX pass): a link peeks its note as an editor you can write in and
/// ⌘↩ docks it in a split; the link picker makes the note it names; Back
/// swipes over the live previous page.
final class SignatureFlowUITests: KoreFlowTestCase {
    private var vault: String { ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "" }

    private func read(_ path: String) -> String {
        (try? String(contentsOfFile: vault + "/" + path, encoding: .utf8)) ?? ""
    }

    /// The vault's Markdown file holding `marker`, waited for.
    private func file(holding marker: String, _ check: (String) -> Bool = { _ in true }) -> String {
        for _ in 0..<30 {
            let files = FileManager.default.enumerator(atPath: vault)?.compactMap { $0 as? String }
                .filter { $0.hasSuffix(".md") && !$0.hasPrefix(".") } ?? []
            for path in files {
                let text = read(path)
                if text.contains(marker), check(text) { return text }
            }
            sleep(1)
        }
        return ""
    }

    /// Right-clicks down the note's lines of links until the menu offers the peek.
    private func peekMenu(_ app: XCUIApplication) -> XCUIElement? {
        let editor = app.textViews.firstMatch
        for step in 0..<12 {
            editor.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.35 + Double(step) * 0.03)).rightClick()
            let peek = app.menuItems["Peek Note"].firstMatch
            if peek.waitForExistence(timeout: 2) { return peek }
            app.typeKey(.escape, modifierFlags: [])
        }
        return nil
    }

    /// The peek edits the linked note in place; ⌘↩ docks it beside the page.
    func testAPeekEditsTheLinkedNoteAndCommandReturnDocksIt() {
        let app = launch()
        quickOpen(app, "Peek flow")
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 15), "the note with the links opens")
        sleep(2)
        guard let peek = peekMenu(app) else { return XCTFail("a link's menu offers Peek Note") }
        peek.click()
        let card = element(app, "note.peek")
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the peek opens beside the link")
        sleep(1)
        shot(app, "peek-open")
        app.typeText("Peekflow typed in the peek")
        let target = file(holding: "Peekflow typed in the peek")
        XCTAssertTrue(target.contains("# Peek target"), "what is typed in the peek lands in the linked note: \(target)")
        shot(app, "peek-typed")
        app.typeKey(.return, modifierFlags: .command)
        shot(app, "peek-dock-key")
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: card)
        wait(for: [gone], timeout: 10)
        let docked = expectation(for: NSPredicate(format: "count >= 2"), evaluatedWith: app.textViews)
        wait(for: [docked], timeout: 10)
        let texts = app.textViews.allElementsBoundByIndex.map { $0.value as? String ?? "" }
        XCTAssertTrue(texts.contains { $0.contains("Peekflow typed in the peek") }, "⌘↩ docked the peeked note in a split")
        XCTAssertTrue(texts.contains { $0.contains("Peek flow") }, "the page with the link stays beside it")
        shot(app, "peek-docked")
    }

    /// Selected words, ⌘K: the picker offers a new note by that name, and
    /// picking it makes the note and links the words to it.
    func testTheLinkPickerMakesTheNoteItLinks() {
        let app = launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 30), "today's daily has its editor")
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("\rLinkflow Fresh Idea")
        _ = file(holding: "Linkflow Fresh Idea")
        // The three words, not a list marker the line may have taken.
        for _ in 0..<3 { app.typeKey(.leftArrow, modifierFlags: [.option, .shift]) }
        app.typeKey("k", modifierFlags: .command)
        let create = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'New note “Linkflow Fresh Idea”'")).firstMatch
        let offered = create.waitForExistence(timeout: 10)
        shot(app, "link-picker-create")
        if !offered { print("[e2e] link picker: \(app.popovers.firstMatch.debugDescription.prefix(1500))") }
        XCTAssertTrue(offered, "the picker offers to make the note")
        create.click()
        // `[[Linkflow Fresh Idea]]`, or `[[linkflow-fresh-idea|Linkflow Fresh Idea]]` in a vault that slugs file names.
        let daily = file(holding: "Linkflow Fresh Idea]]")
        XCTAssertFalse(daily.isEmpty, "the words became a link to the new note")
        let made = file(holding: "# Linkflow Fresh Idea")
        XCTAssertFalse(made.isEmpty, "the note was made, titled as the words")
        shot(app, "link-picker-linked")
    }

    /// Back, held half way: the previous page is live under the one leaving;
    /// let go past the line, it is the page.
    func testBackSwipeShowsTheLivePreviousPage() {
        let app = launch(["-KoreSwipeKeys"])
        quickOpen(app, "Swipe flow alpha")
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 15), "the first note opens")
        sleep(1)
        quickOpen(app, "Swipe flow beta")
        sleep(2)
        app.typeKey("[", modifierFlags: [.command, .option, .control])
        let both = expectation(for: NSPredicate(format: "count >= 2"), evaluatedWith: app.textViews)
        wait(for: [both], timeout: 10)
        var texts = app.textViews.allElementsBoundByIndex.map { $0.value as? String ?? "" }
        XCTAssertTrue(texts.contains { $0.contains("Swipeflow alpha body") }, "the previous page is built under the fingers")
        XCTAssertTrue(texts.contains { $0.contains("Swipeflow beta body") }, "the page leaving is still on screen")
        shot(app, "swipe-half")
        app.typeKey("[", modifierFlags: [.command, .option, .control])
        sleep(2)
        texts = app.textViews.allElementsBoundByIndex.map { $0.value as? String ?? "" }
        XCTAssertTrue(texts.contains { $0.contains("Swipeflow alpha body") }, "the swipe landed on the previous page")
        XCTAssertFalse(texts.contains { $0.contains("Swipeflow beta body") }, "the page it left is gone")
        shot(app, "swipe-landed")
    }

    /// The peek and a half-way swipe in dark, for the before/after page.
    func testThePeekAndTheSwipeInDark() {
        let app = launch(["-kore.mac.theme", "dark", "-KoreSwipeKeys"])
        quickOpen(app, "Swipe flow alpha")
        sleep(1)
        quickOpen(app, "Peek flow")
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 15), "the note with the links opens")
        sleep(2)
        guard let peek = peekMenu(app) else { return XCTFail("a link's menu offers Peek Note") }
        peek.click()
        XCTAssertTrue(element(app, "note.peek").waitForExistence(timeout: 10), "the peek opens")
        sleep(1)
        shot(app, "dark-peek-open")
        app.typeKey(.escape, modifierFlags: [])
        let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element(app, "note.peek"))
        wait(for: [closed], timeout: 10)
        app.typeKey("[", modifierFlags: [.command, .option, .control])
        sleep(1)
        shot(app, "dark-swipe-half")
        app.typeKey("]", modifierFlags: [.command, .option, .control])
    }
}
