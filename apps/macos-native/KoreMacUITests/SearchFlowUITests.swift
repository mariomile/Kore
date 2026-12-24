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

    /// ⌘K right after a click on a button in the note: what is typed goes into
    /// the search, with no click on its field first. (Before: it went to the
    /// sidebar's button, and a space folded the sidebar.)
    func testSearchTakesTheKeysAfterAClickOnBacklinks() {
        let app = launch()
        quickOpen(app, "Keysflow harbor")
        let backlinks = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Incoming backlinks'")).firstMatch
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
