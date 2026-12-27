import XCTest

/// ⌘K search on the real app over `ios-native/ci/make-rank-vault.py`: a quote
/// from a long note's body finds that note above short notes that hold the
/// same words apart, and two notes with one title both show with their
/// folders (Mario 2026-12-21, a Naval highlight that sat 6th to 13th).
final class SearchFlowUITests: KoreFlowTestCase {
    private func search(_ app: XCUIApplication, _ query: String) {
        app.typeKey(.escape, modifierFlags: [])
        // The menu's own item, as a person picks it: ⌘K needs the window to have the keys.
        let item = app.menuItems["Search…"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "the menu offers Search…")
        item.click()
        sleep(1)
        app.typeKey("a", modifierFlags: .command)
        app.typeText(query)
        sleep(2)
        let shown = app.staticTexts.allElementsBoundByIndex.prefix(40).map { ($0.value as? String) ?? $0.label }
        print("[e2e] “\(query)” on screen: \(shown)")
    }

    /// The titles on screen named `title`, top to bottom.
    private func titles(_ app: XCUIApplication, _ title: String) -> [XCUIElement] {
        app.staticTexts.matching(NSPredicate(format: "value == %@ OR label == %@", title, title)).allElementsBoundByIndex
            .filter(\.exists).sorted { $0.frame.minY < $1.frame.minY }
    }

    func testAQuoteFindsTheNoteThatSaysItFirst() {
        let app = launch(vault: "KORE_UITEST_RANK_VAULT")
        for (n, query) in ["Health, love, and your mission", "Nothing else matters", "health, love"].enumerated() {
            search(app, query)
            if n == 0 { shot(app, "search-quote") }
            let found = titles(app, "The Almanack")
            XCTAssertFalse(found.isEmpty, "“\(query)” finds the highlights note")
            let days = (1...6).flatMap { titles(app, "Day \($0)") }.map(\.frame.minY)
            print("[e2e] “\(query)”: almanack y=\(found.map(\.frame.minY)) days y=\(days.sorted())")
            if let top = found.first?.frame.minY, let firstDay = days.min() {
                XCTAssertLessThan(top, firstDay, "“\(query)” ranks the note that says it above the scattered ones")
            }
        }
    }

    func testSameTitleNotesBothShowWithTheirFolders() {
        let app = launch(vault: "KORE_UITEST_RANK_VAULT")
        search(app, "almanack")
        shot(app, "search-same-title")
        // In the list: the preview beside it names the picked one too.
        let rows = titles(app, "The Almanack").map(\.frame), left = rows.map(\.minX).min() ?? 0
        XCTAssertEqual(rows.filter { $0.minX < left + 8 }.count, 2, "both notes titled The Almanack show")
        let places = app.staticTexts.allElementsBoundByIndex.map { ($0.value as? String) ?? $0.label }.filter { $0.contains("Books") }
        print("[e2e] places: \(places)")
        XCTAssertTrue(places.contains { $0.contains("Readwise") }, "one row says Readwise")
        XCTAssertTrue(places.contains { !$0.contains("Readwise") }, "the other says another folder")
    }

    /// A new pane's search keeps the recent notes from a letter to its
    /// results: the list went empty at every one. Return opens
    /// none of them. Answers are held back, so there is time to look.
    func testANewPanesSearchKeepsItsNotesUntilTheResults() {
        let app = launch(["-KoreSearchHold", "6"])
        menu(app, "Split Right")
        let field = app.textFields.matching(NSPredicate(format: "label == 'Open in this pane' OR placeholderValue BEGINSWITH 'Open a note'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the split shows its launcher")
        // The notes listed under `heading` in the field's column, nil without that heading.
        // The heading starts left of the field's words, and a row is a button.
        // One picture of the screen: a question per row could outlast the wait.
        let notes = { (heading: String) -> [String]? in
            var texts: [XCUIElementSnapshot] = [], buttons: [XCUIElementSnapshot] = [], fields: [XCUIElementSnapshot] = []
            func walk(_ element: XCUIElementSnapshot) {
                switch element.elementType {
                case .staticText: texts.append(element)
                case .button: buttons.append(element)
                case .textField where element.label == "Open in this pane" || element.placeholderValue?.hasPrefix("Open a note") == true: fields.append(element)
                default: break
                }
                element.children.forEach(walk)
            }
            do { walk(try app.snapshot()) } catch { print("[e2e] launcher: no picture of the screen: \(error)") }
            guard let column = fields.first?.frame.insetBy(dx: -40, dy: 0) else { return nil }
            let under = { (element: XCUIElementSnapshot, top: CGFloat) in
                element.frame.minY >= top && element.frame.minX >= column.minX && element.frame.maxX <= column.maxX
            }
            guard let title = texts.first(where: { under($0, column.maxY) && ($0.value as? String == heading || $0.label == heading) }) else { return nil }
            return buttons.filter { under($0, title.frame.maxY) }.map(\.label)
        }
        let settled = { (heading: String) -> [String] in
            for _ in 0..<20 where notes(heading) == nil { usleep(500_000) }
            return notes(heading) ?? []
        }
        let recent = settled("Recent")
        print("[e2e] launcher, recent: \(recent)")
        XCTAssertFalse(recent.isEmpty, "the launcher lists the recent notes")
        field.click()
        field.typeText("a\r")
        XCTAssertEqual(notes("Recent"), recent, "the recent notes stay while the letter is looked up")
        shot(app, "launcher-first-letter")
        let found = settled("Notes")
        print("[e2e] launcher, found: \(found)")
        XCTAssertFalse(found.isEmpty, "the results are listed")
        XCTAssertNil(notes("Recent"), "they take the recent notes' place")
        shot(app, "launcher-found")
    }

    /// A folder's own Filter field finds a note by its text too, and its row
    /// says the sentence; the folder's other notes stay out.
    func testAFolderFilterFindsANoteByItsText() {
        let app = launch(["-kore.mac.notesLayout", "list"], vault: "KORE_UITEST_RANK_VAULT")
        let input = app.buttons["Input"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 30), "the sidebar lists the folder")
        input.click()
        // The table's own rows, which say how many notes a folder holds: Input has a Books too.
        for folder in ["Readwise", "Books"] {
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", folder + ", ")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 15), "\(folder) is there to open")
            row.click()
            XCTAssertTrue(row.waitForNonExistence(timeout: 5), "\(folder) opens")
        }
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Filter notes'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the folder has its filter")
        let note = app.buttons["The Almanack"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10), "the folder lists its note")
        field.click()
        // Said once, some 40 KB into the note: neither its title nor its first lines.
        app.typeText("nothing else matters")
        XCTAssertTrue(note.waitForExistence(timeout: 5), "the filter reads the note's text")
        sleep(1)
        XCTAssertTrue(note.exists, "and keeps it")
        shot(app, "folder-filter-text")
        app.typeText(" zebra")
        XCTAssertTrue(note.waitForNonExistence(timeout: 5), "words the note does not say take it away")
    }

    /// ⌘K right after a click on a button in the note: what is typed goes into
    /// the search, with no click on its field first. (Before: it went to the
    /// sidebar's button, and a space folded the sidebar.)
    func testSearchTakesTheKeysAfterAClickOnBacklinks() {
        let app = launch()
        quickOpen(app, "Keysflow harbor")
        let backlinks = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Incoming backlink'")).firstMatch
        XCTAssertTrue(backlinks.waitForExistence(timeout: 30), "the note lists its backlink")
        reveal(app, backlinks)
        let folder = element(app, "sidebar.folder.Archive")
        XCTAssertTrue(folder.isHittable, "the sidebar shows")
        for round in ["first", "second"] {
            backlinks.click()
            sleep(1)
            app.typeKey("k", modifierFlags: .command)
            let field = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Search notes'")).firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 10), "⌘K opens the search")
            sleep(1)
            app.typeText("Keysflow source")
            XCTAssertEqual(field.value as? String, "Keysflow source", "the \(round) search takes what is typed")
            if round == "first" { shot(app, "search-after-backlinks") }
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(field.waitForNonExistence(timeout: 5), "Esc closes it")
            XCTAssertTrue(folder.isHittable, "the space did not fold the sidebar")
        }
    }
}
