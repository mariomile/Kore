import AppKit
import XCTest

/// Pages inside a note on the real app, as Tauri keeps them: a card in the
/// note that opens in place, made with ⌥⌘P or `/page`, its lines kept in the
/// note's own file. Shots in light and dark for the look.
final class PageFlowUITests: KoreBlockFlowTestCase {
    // CI seeds the notes (seed-flows.py). "Page key flow" is typed in by
    // several flows: one that reads its whole text has a note of its own.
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

        app.typeKey(",", modifierFlags: [.command, .shift])
        XCTAssertTrue(page.waitForExistence(timeout: 10), "out of the page, its card is back")
        XCTAssertFalse(crumb.exists)
        XCTAssertTrue((page.value as? String ?? "").contains("Copy the passports"), "the card shows the new lines")
        shot(app, "page-closed-again")
    }

    func testTheKeysAndTheSlashMenuMakePages() {
        let (app, editor) = open("Page make flow")
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("\r- Keyflow idea\r\tKeyflow detail")
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey("p", modifierFlags: [.command, .option])
        holds(editor, #"- Keyflow idea \^page-[a-z0-9]{6}\n(\t|  )- Keyflow detail"#, "⌥⌘P made the bullet a page")
        let page = card(app, "Keyflow idea")
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        // The caret stands after the card: what is typed now is not in the page.
        app.typeText("- Slashflow /page")
        sleep(1)
        shot(app, "page-slash")
        app.typeText("\r")
        holds(editor, #"(\t|  )- Keyflow detail\n- Slashflow \^page-[a-z0-9]{6}"#, "/page made its line a page of this note")
        XCTAssertTrue(card(app, "Slashflow").waitForExistence(timeout: 10))
        shot(app, "page-made")

        // Open, ⌥⌘P again makes it words, its line out beside it and nothing left of the page.
        click(page)
        XCTAssertTrue(element(app, "zoom.crumb").waitForExistence(timeout: 10))
        app.typeKey("p", modifierFlags: [.command, .option])
        holds(editor, #"\nKeyflow idea\n- Keyflow detail\n"#, "⌥⌘P took the page back")
        XCTAssertFalse(element(app, "zoom.crumb").exists, "the note shows again")
    }

    /// The arrow after a page's title opens it where it is and closes it, as
    /// ⌥⌘] and ⌥⌘[ do; a click on the rest still opens it full size.
    func testAPageOpensWhereItIs() { openInPlace([], "light") }

    func testAPageOpensWhereItIsInTheDarkTheme() { openInPlace(["-kore.mac.theme", "midnight"], "dark") }

    private func openInPlace(_ extra: [String], _ theme: String) {
        let (app, editor) = open("Page place flow \(theme)", extra)
        let page = card(app, "Place plan"), before = text(editor)
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        let expand = app.buttons.matching(NSPredicate(format: "label == 'Expand page'")).firstMatch
        let collapse = app.buttons.matching(NSPredicate(format: "label == 'Collapse page'")).firstMatch
        XCTAssertTrue(expand.waitForExistence(timeout: 5), "a page starts closed, with its arrow")
        shot(app, "page-place-shut-\(theme)")
        pointerFinds(expand, "closed", app)
        expand.click()
        XCTAssertTrue(collapse.waitForExistence(timeout: 5), "it is open")
        XCTAssertFalse(element(app, "zoom.crumb").exists, "where it was, the note around it")
        pointerFinds(collapse, "open", app)
        shot(app, "page-place-open-\(theme)")

        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey("[", modifierFlags: [.command, .option])
        XCTAssertTrue(expand.waitForExistence(timeout: 5), "⌥⌘[ from inside closes it")
        XCTAssertEqual(text(editor), before, "never an edit")
        expand.click()
        XCTAssertTrue(collapse.waitForExistence(timeout: 5))
        collapse.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 200, dy: 0)).click()
        XCTAssertTrue(element(app, "zoom.crumb").waitForExistence(timeout: 5), "the rest of the row opens it full size")
        app.typeKey(",", modifierFlags: [.command, .shift])
        XCTAssertTrue(collapse.waitForExistence(timeout: 5), "back in the note it is still open")
        pointerFinds(collapse, "back from full size", app)
        collapse.click()
        XCTAssertTrue(expand.waitForExistence(timeout: 5))
    }

    /// The pointer on `arrow` finds it, not the card it is drawn on, once the
    /// page has faded in. A red one names what is there.
    private func pointerFinds(_ arrow: XCUIElement, _ when: String, _ app: XCUIApplication) {
        let start = Date()
        while !arrow.isHittable, Date().timeIntervalSince(start) < 5 { usleep(50_000) }
        print("[e2e] page arrow \(when): \(arrow.isHittable ? "found" : "covered") after \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        guard !arrow.isHittable else { return }
        let middle = CGPoint(x: arrow.frame.midX, y: arrow.frame.midY)
        // One snapshot: asking each element takes minutes.
        let there = app.debugDescription.split(separator: "\n").filter { line in
            guard let from = line.range(of: "{{"), let to = line.range(of: "}}") else { return false }
            let sides = line[from.upperBound..<to.lowerBound].components(separatedBy: CharacterSet(charactersIn: "{}, ")).compactMap(Double.init)
            return sides.count == 4 && CGRect(x: sides[0], y: sides[1], width: sides[2], height: sides[3]).contains(middle)
        }
        for line in there { print("[e2e] there: \(line.prefix(200))") }
        XCTFail("\(when), the pointer on the arrow at \(middle) doesn't find it")
    }

    /// The handle's menu on one of several selected blocks acts on them all.
    func testTheHandlesMenuActsOnTheSelectedBlocks() {
        let (app, editor) = open("Page handle flow")
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(.upArrow, modifierFlags: .shift)
        turn(app, "Handle second", in: editor, into: "To-do", shot: "page-handle-menu")
        holds(editor, #"Handle first\n\n- \[ \] Handle second\n\n- \[ \] Handle third$"#, "both are to-dos")
        shot(app, "page-handle-tasks")
        app.typeKey("z", modifierFlags: .command)
        holds(editor, #"Handle first\n\nHandle second\n\nHandle third$"#, "one Undo")
    }

    /// Several blocks selected, ⌥⌘P: one page with the heading's name, the
    /// others in it, and ⌘Z puts them back.
    func testSelectedBlocksBecomeOnePage() {
        let (app, editor) = open("Page gather flow")
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeKey(.escape, modifierFlags: [])
        // The nested line, the item it is in, the heading.
        for _ in 0..<3 { app.typeKey(.upArrow, modifierFlags: .shift) }
        shot(app, "page-gather-selected")
        app.typeKey("p", modifierFlags: [.command, .option])
        holds(editor, #"Start here\.\n\n- Gather plan \^page-[a-z0-9]{6}\n  - Gather hotel\n    - Two nights\n\n  Gather last"#, "one page")
        let page = card(app, "Gather plan")
        XCTAssertTrue(page.waitForExistence(timeout: 10), "it shows as a card")
        shot(app, "page-gather-made")
        app.typeKey("z", modifierFlags: .command)
        holds(editor, #"## Gather plan\n\n- Gather hotel\n  - Two nights\n\nGather last"#, "one Undo")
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

        // ⌘A, the whole page at the second one, and Delete empty the page, which stays one.
        app.typeKey("a", modifierFlags: .command)
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: [])
        app.typeText("Emptied")
        holds(editor, #"- Emptied \^page-gu4rd1\n\nAfter the card\."#, "the page is empty, and a page")
        shot(app, "page-emptied")
    }

    /// "Page find flow" says tangerine three times: in its first page, in
    /// plain sight, and in its second page, the last two past the part of a
    /// long note that is styled at once.
    func testFindStepsBothWaysIntoThePagesThatHoldTheMatches() {
        let (app, editor) = open("Page find flow")
        XCTAssertTrue(card(app, "Found page").waitForExistence(timeout: 10))
        let crumb = element(app, "zoom.crumb")
        find(app, "tangerine")
        isOn(app, 2, "while typing, Find stays on what is in sight")
        XCTAssertFalse(crumb.exists, "no page opened while typing")
        XCTAssertGreaterThan(washed(app), 20, "the match in sight stands out")
        shot(app, "page-find-bar")

        app.buttons["Next match"].firstMatch.click()
        isOn(app, 3, "the arrow goes on to the second page")
        XCTAssertTrue(crumb.waitForExistence(timeout: 10), "which opened")
        app.typeKey(.return, modifierFlags: .shift)
        isOn(app, 2, "⇧Return goes back")
        XCTAssertTrue(crumb.waitForNonExistence(timeout: 10), "out of the page")
        menu(app, "Find Previous")
        isOn(app, 1, "⇧⌘G goes on back, to the first page")
        XCTAssertTrue(crumb.waitForExistence(timeout: 10), "which opened")
        XCTAssertGreaterThan(washed(app), 20, "the match stands out in the page")
        shot(app, "page-found")
        app.buttons["Previous match"].firstMatch.click()
        isOn(app, 3, "before the first comes the last")
        app.typeKey(.return, modifierFlags: [])
        isOn(app, 1, "after the last, the first")

        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element(app, "find.field").waitForNonExistence(timeout: 10), "Escape closes the bar")
        var left = washed(app)
        for _ in 0..<8 where left >= 5 { left = washed(app) }
        XCTAssertLessThan(left, 5, "and takes the washes away")
        app.typeText("Clementine")
        holds(editor, "Hidden Clementine", "the match was left selected, the keys in the note")
    }

    /// Settings over a note being written takes its keys: the first Escape
    /// closes Settings, nothing typed meanwhile lands in the note, and the
    /// caret is back in it after.
    func testSettingsTakesTheKeysOfTheNoteUnderIt() {
        let (app, editor) = open("Page key flow")
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        menu(app, "Settings…")
        let settings = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Connected apps' OR value == 'Connected apps'")).firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "Settings opens")
        sleep(1)
        app.typeText("stray")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(settings.waitForNonExistence(timeout: 5), "one Escape puts Settings away")
        app.typeText("Underneath")
        holds(editor, "Underneath", "the keys are back in the note")
        XCTAssertFalse(text(editor).contains("stray"), "what was typed over Settings stays out of the note")
    }

    /// Search opened and put away while writing: the next words go on in the
    /// note, with no click. (Before: they went nowhere.)
    func testTheNoteHasItsKeysBackAfterSearch() {
        let (app, editor) = open("Page key flow")
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeKey("k", modifierFlags: .command)
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Search notes'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "⌘K opens the search")
        sleep(1)
        app.typeText("stray")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "Escape puts it away")
        app.typeText("Afterwards")
        holds(editor, "Afterwards", "the keys are back in the note")
        XCTAssertFalse(text(editor).contains("stray"), "what was searched for stays out of the note")
    }

    func testFindInTheDarkTheme() {
        let (app, _) = open("Page find flow", ["-kore.mac.theme", "dark"])
        find(app, "in sight")
        isOn(app, 1, of: 1, "the words in sight")
        XCTAssertGreaterThan(washed(app), 20, "the match stands out in the dark")
        shot(app, "find-dark")
    }

    private func find(_ app: XCUIApplication, _ words: String) {
        app.typeKey("f", modifierFlags: .command)
        let field = element(app, "find.field")
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the find bar is open")
        field.typeText(words)
    }

    /// The bar says which match it is on.
    private func isOn(_ app: XCUIApplication, _ match: Int, of total: Int = 3, _ what: String) {
        let words = "Match \(match) of \(total)"
        let count = app.descendants(matching: .any).matching(identifier: "find.count")
        let there = count.matching(NSPredicate(format: "label == %@ OR value == %@", words, words)).firstMatch
        XCTAssertTrue(there.waitForExistence(timeout: 10), "\(what): \(words), not \(count.firstMatch.exists ? count.firstMatch.label : "no count")")
    }

    /// How many sampled pixels of the window wear `MacTokens.foundActiveNS`,
    /// under its title bar and the yellow button there. Any strong yellow
    /// counts: each Mac's screen gives the same colour a little differently,
    /// and nothing else in these notes is yellow.
    private func washed(_ app: XCUIApplication) -> Int {
        usleep(500_000)
        guard let tiff = app.windows.firstMatch.screenshot().image.tiffRepresentation, let map = NSBitmapImageRep(data: tiff) else { return 0 }
        var count = 0
        for x in stride(from: 0, to: map.pixelsWide, by: 3) {
            for y in stride(from: map.pixelsHigh / 14, to: map.pixelsHigh, by: 3) {
                guard let color = map.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if color.redComponent - color.blueComponent > 0.3, color.greenComponent - color.blueComponent > 0.2 { count += 1 }
            }
        }
        return count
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
