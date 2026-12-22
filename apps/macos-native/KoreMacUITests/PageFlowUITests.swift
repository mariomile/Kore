import XCTest

/// Pages inside a note on the real app, as Tauri keeps them: a card in the
/// note that opens in place, made with ⌥⌘P or `/page`, its lines kept in the
/// note's own file. Shots in light and dark for the look.
final class PageFlowUITests: KoreFlowTestCase {
    // CI seeds "Page flow" (a page and a list), "Page key flow" (empty) and
    // "Page move target" (macos-native-proto.yml).
    private func open(_ note: String, _ extra: [String] = []) -> (XCUIApplication, XCUIElement) {
        let app = launch(extra)
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, note)
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        sleep(1)
        return (app, editor)
    }

    private func holds(_ editor: XCUIElement, _ pattern: String, _ what: String) {
        let matches = NSPredicate { [weak self] _, _ in self?.text(editor).range(of: pattern, options: .regularExpression) != nil }
        let done = XCTWaiter.wait(for: [expectation(for: matches, evaluatedWith: nil)], timeout: 10)
        XCTAssertEqual(done, .completed, what + ": " + text(editor).replacingOccurrences(of: "\n", with: "⏎"))
    }

    private func text(_ editor: XCUIElement) -> String { editor.value as? String ?? "" }

    /// The card is drawn, an AX element without a view: click its middle.
    private func click(_ card: XCUIElement) { card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click() }

    private func card(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "editor.page").matching(NSPredicate(format: "label == %@", "Open " + title)).firstMatch
    }

    func testAPageIsACardThatOpensAndKeepsWhatIsWrittenInIt() {
        let (app, editor) = open("Page flow")
        let page = card(app, "Trip plan")
        XCTAssertTrue(page.waitForExistence(timeout: 10), "the page shows as a card")
        XCTAssertTrue((page.value as? String ?? "").contains("Book the flights"), "the card says what is in the page")
        shot(app, "page-card")

        click(page)
        let crumb = element(app, "zoom.crumb")
        XCTAssertTrue(crumb.waitForExistence(timeout: 10), "the page opened in place")
        XCTAssertFalse(page.exists, "an open page is no card")
        shot(app, "page-open")

        // Return in the title starts the page's first bullet, under the page in the file.
        app.typeText("\rCopy the passports\rAsk Ada")
        holds(editor, #"- Trip plan \^page-tr1p01\n  - Copy the passports\n  - Ask Ada\n  - Book the flights"#, "the new lines are in the page")
        // An empty bullet ends the list, a heading typed there stays in the page.
        app.typeText("\r\r## Before we go")
        holds(editor, #"  - Ask Ada\n\s*  ## Before we go\n"#, "a heading stays in the page")
        shot(app, "page-written")

        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(page.waitForExistence(timeout: 10), "out of the page, its card is back")
        XCTAssertFalse(crumb.exists)
        XCTAssertTrue((page.value as? String ?? "").contains("Copy the passports"), "the card shows the new lines")
        shot(app, "page-closed-again")
    }

    func testTheKeysAndTheSlashMenuMakePages() {
        let (app, editor) = open("Page key flow")
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("\r- Keyflow idea\r\tKeyflow detail")
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey("p", modifierFlags: [.command, .option])
        holds(editor, #"- Keyflow idea \^page-[a-z0-9]{6}\n\t- Keyflow detail"#, "⌥⌘P made the bullet a page")
        let page = card(app, "Keyflow idea")
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        // The caret stands after the card: what is typed now is not in the page.
        app.typeText("- Slashflow /page")
        sleep(1)
        shot(app, "page-slash")
        app.typeText("\r")
        holds(editor, #"\t- Keyflow detail\n- Slashflow \^page-[a-z0-9]{6}"#, "/page made its line a page of this note")
        XCTAssertTrue(card(app, "Slashflow").waitForExistence(timeout: 10))
        shot(app, "page-made")

        // Open, ⌥⌘P again makes it an ordinary bullet.
        click(page)
        XCTAssertTrue(element(app, "zoom.crumb").waitForExistence(timeout: 10))
        app.typeKey("p", modifierFlags: [.command, .option])
        holds(editor, #"- Keyflow idea\n\t- Keyflow detail"#, "⌥⌘P took the page back")
    }

    /// Nothing typed or deleted around a page reaches the lines it hides.
    func testDeletesAroundAPageLeaveItsLinesAlone() {
        let (app, editor) = open("Page guard flow")
        let page = card(app, "Guard page")
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        let whole = #"- Guard page \^page-gu4rd1\n  - First thing\n  - Hidden marmalade\n"#
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeKey(.upArrow, modifierFlags: .option)
        // ⌥⌫ at the start of the line under the card selects the card, it takes no word from it.
        app.typeKey(.delete, modifierFlags: .option)
        sleep(1)
        holds(editor, whole, "the page's last word is still there")

        // → from the title goes to the first line's words, and a letter lands in them.
        click(page)
        XCTAssertTrue(element(app, "zoom.crumb").waitForExistence(timeout: 10))
        app.typeKey(.rightArrow, modifierFlags: [])
        app.typeKey(.delete, modifierFlags: .option)
        sleep(1)
        holds(editor, #"- Guard page[^\n]* \^page-gu4rd1\n"#, "the title is still a page's")
        app.typeKey("z", modifierFlags: .command)

        // ⌘A and Delete empty the page, which stays one.
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: [])
        app.typeText("Emptied")
        holds(editor, #"- Emptied \^page-gu4rd1\n\nAfter the card\."#, "the page is empty, and a page")
        shot(app, "page-emptied")
    }

    func testFindOpensThePageThatHoldsTheMatch() {
        let (app, editor) = open("Page find flow")
        editor.click()
        XCTAssertTrue(card(app, "Found page").waitForExistence(timeout: 10))
        app.typeKey("f", modifierFlags: .command)
        // In the window: the Help menu has a search field of its own.
        let field = app.windows.firstMatch.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the find bar is open")
        shot(app, "page-find-bar")
        field.typeText("tangerine")
        sleep(1)
        field.typeText("\r")
        sleep(1)
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? ""
        let logs = URL(fileURLWithPath: home).appendingPathComponent("Library/Logs/app.kore.native.mac")
        for file in (try? FileManager.default.contentsOfDirectory(at: logs, includingPropertiesForKeys: nil)) ?? [] {
            for line in ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n") where line.contains("find_probe") { print("[e2e] \(line)") }
        }
        XCTAssertTrue(element(app, "zoom.crumb").waitForExistence(timeout: 10), "the page opened on the match")
        shot(app, "page-found")
    }

    func testMoveToNoteFromTheKeyboard() {
        let (app, editor) = open("Page key flow")
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("\r- Moveflow line")
        app.typeKey("m", modifierFlags: [.command, .shift])
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Move to note'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "⇧⌘M asks which note")
        shot(app, "page-move")
        field.click()
        field.typeText("Page move target")
        sleep(1)
        field.typeText("\r")
        let gone = expectation(for: NSPredicate { [weak self] _, _ in self?.text(editor).contains("Moveflow line") == false }, evaluatedWith: nil)
        wait(for: [gone], timeout: 10)
        let target = (ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "") + "/Page move target.md"
        let landed = expectation(for: NSPredicate { _, _ in (try? String(contentsOfFile: target, encoding: .utf8))?.contains("- Moveflow line") == true }, evaluatedWith: nil)
        wait(for: [landed], timeout: 10)
    }

    func testPagesInTheDarkTheme() {
        let (app, _) = open("Page flow", ["-kore.mac.theme", "dark"])
        let page = card(app, "Trip plan")
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        shot(app, "page-card-dark")
        click(page)
        XCTAssertTrue(element(app, "zoom.crumb").waitForExistence(timeout: 10))
        shot(app, "page-open-dark")
    }
}
