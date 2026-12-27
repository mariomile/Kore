import XCTest

/// A collection embedded in a note (Tauri's embedded-collection.tsx) on the
/// real app: its Layout menu turns the table into a board, written into the
/// fence; Remove view from note takes the fence out; Undo puts each back.
final class EmbedFlowUITests: KoreFlowTestCase {
    func testAnEmbeddedCollectionChangesLayoutAndLeavesTheNote() {
        // CI seeds "Embed flow": ```collection tag: project``` at its top (macos-native-proto.yml).
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "Embed flow")

        let editor = app.textViews.firstMatch
        let layout = named(app, "Layout")
        let found = layout.waitForExistence(timeout: 20)
        shot(app, "embed-table")
        if !found { print("[e2e] embed tree: " + app.windows.firstMatch.debugDescription.split(separator: "\n").filter { $0.contains("embed") || $0.contains("Layout") || $0.contains("Project Atlas") }.prefix(20).joined(separator: " | ")) }
        XCTAssertTrue(found, "the embed shows its Layout menu")
        XCTAssertTrue(app.staticTexts["Status"].firstMatch.exists, "the table names its columns")
        pick(app, "Board", from: layout)
        let written = NSPredicate(format: "value CONTAINS 'view: board'")
        wait(for: [expectation(for: written, evaluatedWith: editor)], timeout: 10)
        XCTAssertTrue(app.staticTexts["Planning"].waitForExistence(timeout: 10), "the board shows its lanes")
        shot(app, "embed-board")

        undo(app)
        wait(for: [expectation(for: NSPredicate(format: "NOT (value CONTAINS 'view: board')"), evaluatedWith: editor)], timeout: 10)

        let remove = named(app, "Remove view from note")
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "the embed offers Remove view from note")
        remove.click()
        wait(for: [expectation(for: NSPredicate(format: "NOT (value CONTAINS '```collection')"), evaluatedWith: editor)], timeout: 10)
        shot(app, "embed-removed")
        undo(app)
        wait(for: [expectation(for: NSPredicate(format: "value CONTAINS '```collection'"), evaluatedWith: editor)], timeout: 10)
    }

    /// A reusable collection (collection-definition-dialog.tsx): the embed
    /// lists what its note picks, and a note taken out by a right-click, one
    /// added from the foot and one picked in Configure view are written there.
    /// It leaves the definition able to run again.
    func testAReusableCollectionIsShownAndChangedFromItsEmbed() {
        let app = launch(), definition = "Readingflow view.md"
        quickOpen(app, "Reusable embed")
        let card = element(app, "embed.collection")
        XCTAssertTrue(card.waitForExistence(timeout: 20), "the embed is drawn")
        func row(_ title: String) -> XCUIElement { card.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", title, title)).firstMatch }
        XCTAssertTrue(row("Atlasflow").waitForExistence(timeout: 15), "a book on the shelf is in")
        XCTAssertTrue(row("Ferryflow").exists)
        XCTAssertFalse(row("Tidesflow").exists, "a book on no shelf is not")
        shot(app, "embed-reusable")

        row("Ferryflow").rightClick()
        app.menuItems["Remove from collection"].firstMatch.click()
        XCTAssertTrue(row("Ferryflow").waitForNonExistence(timeout: 10), "it leaves the view")
        XCTAssertTrue(comesTrue { noteText(definition).contains("exclude:\n        - Ferryflow.md") }, noteText(definition))
        XCTAssertTrue(noteText("Ferryflow.md").contains("tags: [flowbook]"), "and its note stays as it was")

        addBack(app, "Ferryflow", shot: "embed-reusable-add")
        XCTAssertTrue(row("Ferryflow").waitForExistence(timeout: 10), "it is back")
        XCTAssertTrue(comesTrue { noteText(definition).contains("exclude: []") }, noteText(definition))

        named(app, "Configure view").click()
        let find = element(app, "collection.search")
        XCTAssertTrue(find.waitForExistence(timeout: 10), "the dialog opens")
        shot(app, "embed-reusable-configure")
        find.click()
        app.typeText("Tidesflow")
        let choice = element(app, "kore.dialog").buttons["Tidesflow"].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "the words narrow the notes")
        reveal(app, choice)
        choice.click()
        element(app, "collection.save").click()
        XCTAssertTrue(row("Tidesflow").waitForExistence(timeout: 10), "a note picked by hand is in, shelf or not")
        XCTAssertTrue(noteText(definition).contains("target: \"[[Flow shelf north]]\""), "the rest of the rules stay: \(noteText(definition))")
        shot(app, "embed-reusable-changed")

        row("Tidesflow").rightClick()
        app.menuItems["Remove from collection"].firstMatch.click()
        XCTAssertTrue(row("Tidesflow").waitForNonExistence(timeout: 10))
    }

    /// Several of its notes at once (reusable-collection-actions.tsx): rows
    /// picked with ⌘ take a property of any key, lose it with an empty value,
    /// and leave the collection together. It ends as it began.
    func testSeveralNotesOfAReusableCollectionChangeTogether() {
        let app = launch(), definition = "Readingflow view.md", books = ["Atlasflow", "Ferryflow"]
        quickOpen(app, "Reusable embed")
        let card = element(app, "embed.collection")
        XCTAssertTrue(card.waitForExistence(timeout: 20), "the embed is drawn")
        func row(_ title: String) -> XCUIElement { card.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", title, title)).firstMatch }
        func pickBoth() {
            for title in books { XCTAssertTrue(row(title).waitForExistence(timeout: 15), "\(title) is in the view") }
            XCUIElement.perform(withKeyModifiers: .command) { for title in books { row(title).click() } }
            XCTAssertTrue(named(app, "2 selected").waitForExistence(timeout: 5), "⌘-click picks a row and opens nothing")
        }
        func set(_ key: String, _ value: String, shot name: String? = nil) {
            named(app, "Set property…").click()
            let field = element(app, "loose.key")
            XCTAssertTrue(field.waitForExistence(timeout: 5), "the dialog opens")
            app.typeText("tags")
            XCTAssertTrue(named(app, "Use a non-reserved property key.").waitForExistence(timeout: 5), "a key Kore keeps is refused")
            app.typeKey("a", modifierFlags: .command)
            app.typeText(key)
            element(app, "loose.value").click()
            if !value.isEmpty { app.typeText(value) }
            if let name { shot(app, name) }
            element(app, "kore.dialog").buttons["Set property"].firstMatch.click()
            XCTAssertTrue(named(app, "2 selected").waitForNonExistence(timeout: 5), "the selection goes once it is set")
        }

        pickBoth()
        shot(app, "embed-reusable-selected")
        set("flowstage", "Next", shot: "embed-reusable-property")
        for title in books { XCTAssertTrue(comesTrue { noteText("\(title).md").contains("\nflowstage: Next\n") }, noteText("\(title).md")) }
        pickBoth()
        set("flowstage", "")
        for title in books { XCTAssertTrue(comesTrue { !noteText("\(title).md").contains("flowstage") }, noteText("\(title).md")) }

        pickBoth()
        named(app, "Clear selection").click()
        XCTAssertTrue(named(app, "Add notes").waitForExistence(timeout: 5), "with nothing picked, the foot adds notes")
        pickBoth()
        named(app, "Remove from collection").click()
        for title in books { XCTAssertTrue(row(title).waitForNonExistence(timeout: 10), "\(title) leaves the view") }
        // The flow before may leave another note out: only these two count.
        func leftOut() -> [String] { let out = noteText(definition).components(separatedBy: "exclude:").last ?? ""; return books.filter { out.contains("- \($0).md") } }
        XCTAssertTrue(comesTrue { leftOut() == books }, noteText(definition))
        for title in books { addBack(app, title) }
        for title in books { XCTAssertTrue(row(title).waitForExistence(timeout: 10), "\(title) is back") }
        XCTAssertTrue(comesTrue { leftOut().isEmpty }, noteText(definition))
    }

    /// Add notes at the card's foot, by name.
    private func addBack(_ app: XCUIApplication, _ title: String, shot name: String? = nil) {
        named(app, "Add notes").click()
        let search = app.popovers.textFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), "the foot opens a picker")
        search.click()
        search.typeText(title)
        sleep(1)
        if let name { shot(app, name) }
        search.typeText("\r")
        XCTAssertTrue(search.waitForNonExistence(timeout: 5), "a pick closes it")
    }

    /// Edit > Undo, clicked: a typed ⌘Z doesn't reach the menus on the runner.
    private func undo(_ app: XCUIApplication) {
        let item = app.menuBars.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Undo'")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Edit has Undo")
        item.click()
    }
}
