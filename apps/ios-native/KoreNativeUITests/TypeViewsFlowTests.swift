import XCTest

/// A type's views on the iPhone: made and ordered in the type's sheet, put in
/// a note from "/" and from the view, found by search; and a type made here.
final class TypeViewsFlowTests: KoreFlowTestCase {
    private let type = "tags/trip.md"

    override func setUpWithError() throws {
        try super.setUpWithError()
        try write("---\nkore: tag\nproperties:\n  - key: stage\n    name: Stage\n    type: select\n    options: [Packed, Away]\nviews:\n  - id: every\n    name: Every trip\n    view: table\n  - id: stages\n    name: By stage\n    view: board\n    group: stage\n---\n", to: type)
        try write("---\ntags: [trip]\nstage: Packed\n---\n# Fjord week\n", to: "Fjord week.md")
        try write("---\ntags: [trip]\nstage: Away\n---\n# Dune walk\n", to: "Dune walk.md")
        try write("# Plan\n\nBefore the view.\n", to: "Plan.md")
    }

    func testTheSlashMenuPutsAViewInTheNote() throws {
        launch(theme: scheme)
        try startLine("/trip")
        let cards = app.buttons.matching(identifier: "slash.view")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5), "the type's views show as cards")
        shot("views-slash")
        cards.matching(NSPredicate(format: "label BEGINSWITH 'By stage'")).firstMatch.tap()
        wait("the note names the view") { self.read("Plan.md")?.contains("tag: trip\nsaved: stages") == true }
        XCTAssertTrue(app.buttons["block.view"].firstMatch.waitForExistence(timeout: 10), "and shows it")
        shot("views-block")

        tap(app.buttons["block.view"].firstMatch)
        XCTAssertTrue(app.navigationBars["Views of Trip"].waitForExistence(timeout: 5))
        shot("views-block-choose")
        app.buttons["Every trip"].firstMatch.tap()
        wait("the block shows another view") { self.read("Plan.md")?.contains("saved: every") == true }
    }

    func testANewViewMadeInANoteAsksForItsName() throws {
        launch(theme: scheme)
        try startLine("/trip")
        tap(app.descendants(matching: .any)["slash.newView"].firstMatch)
        let name = app.textFields["view-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 8), "the block's options open on its name")
        shot("views-new-in-note")
        name.typeText("Urgent\n")
        wait("the type has it") { self.read(self.type)?.contains("name: Urgent") == true }
    }

    func testTheViewsSheetOrdersNamesAndDeletes() throws {
        launch(theme: scheme)
        openType()
        tap(app.buttons["type-views"].firstMatch)
        XCTAssertTrue(app.navigationBars["2 views"].waitForExistence(timeout: 5))
        shot("views-sheet")
        let every = app.buttons["Every trip"].firstMatch, stages = app.buttons["By stage"].firstMatch
        stages.press(forDuration: 1, thenDragTo: every, withVelocity: .slow, thenHoldForDuration: 0.5)
        wait("the order is the type's") { self.order == ["By stage", "Every trip"] }
        XCTAssertTrue(app.staticTexts["Trip now opens on “By stage”"].firstMatch.waitForExistence(timeout: 5), "it says what the order does")
        shot("views-sheet-moved")
        app.buttons["Undo"].firstMatch.tap()
        wait("Undo puts it back") { self.order == ["Every trip", "By stage"] }

        tap(app.buttons["Edit By stage"].firstMatch)
        shot("views-edit")
        tap(app.buttons["view-delete"].firstMatch)
        wait("the view is gone") { self.order == ["Every trip"] }
        app.buttons["Undo"].firstMatch.tap()
        wait("and back in its place") { self.order == ["Every trip", "By stage"] }
    }

    func testAnotherViewShowsTheSameNotes() throws {
        launch(theme: scheme)
        openType()
        for (view, lane) in [("By stage", true), ("Every trip", false)] {
            tap(app.buttons["type-views"].firstMatch)
            tap(app.buttons[view].firstMatch)
            XCTAssertTrue(app.navigationBars["2 views"].waitForNonExistence(timeout: 5))
            wait("\(view) is on screen") { self.app.buttons["type-views"].firstMatch.label == "View: \(view)" }
            for title in ["Fjord week", "Dune walk"] {
                let note = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
                XCTAssertTrue(note.waitForExistence(timeout: 5), "\(title) in \(view)")
            }
            shot("views-switch-\(lane ? "board" : "table")")
        }
    }

    func testAViewIsShownInANoteAndFoundBySearch() throws {
        launch(theme: scheme)
        openType()
        tap(app.buttons["type-views"].firstMatch)
        tap(app.buttons["Edit By stage"].firstMatch)
        tap(app.buttons["Show in a note"].firstMatch)
        let plan = app.buttons.matching(identifier: "show-note").matching(NSPredicate(format: "label == 'Plan'")).firstMatch
        XCTAssertTrue(plan.waitForExistence(timeout: 5), "the notes to pick from")
        shot("views-show")
        tap(plan)
        wait("the note has it") { self.read("Plan.md")?.contains("tag: trip\nsaved: stages") == true }
        XCTAssertTrue(app.staticTexts["Added to Plan"].firstMatch.waitForExistence(timeout: 5))

        // Tapped where it stands: `tap` would scroll the page to lift it off the bottom, and the line is gone in a few seconds.
        app.buttons["Open"].firstMatch.tap()
        XCTAssertTrue(app.buttons["block.view"].firstMatch.waitForExistence(timeout: 10), "Open goes to the note with the block")

        try open("search?q=stage")
        let hit = app.buttons["search-view"].firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 8), "search finds the view by its name")
        shot("views-search")
        hit.tap()
        XCTAssertTrue(app.buttons["View: By stage"].firstMatch.waitForExistence(timeout: 8), "and opens the type on it")
    }

    func testATypeIsMadeOnTheIPhone() throws {
        launch(theme: scheme)
        openTypes()
        tap(app.buttons["types-new"].firstMatch)
        let name = app.textFields["type-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5), "it asks for a name")
        tap(app.buttons["type-preset-project"].firstMatch)
        shot("type-new")
        app.buttons["Create"].firstMatch.tap()
        wait("its note is in the vault") { self.read("tags/project.md")?.contains("key: status") == true }
        XCTAssertTrue(app.buttons["type-views"].firstMatch.waitForExistence(timeout: 8), "and its page opens")
        shot("type-new-made")
    }

    func testABlockOfAGoneViewOrTypeSaysSo() throws {
        try write("# Lost\n\n```collection\ntag: trip\nsaved: lost\n```\n\nBetween.\n\n```collection\ntag: gone\n```\n\nThe end.\n", to: "Lost.md")
        try write("---\ntags: [gone]\n---\n# Left behind\n", to: "Left behind.md")
        launch(theme: scheme)
        try open("open?path=Lost.md")
        XCTAssertTrue(app.staticTexts["This view was deleted"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["No longer a type"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Left behind"].firstMatch.exists, "with the notes that keep the tag")
        shot("views-gone")
        tap(app.buttons["Choose a view"].firstMatch)
        tap(app.buttons["By stage"].firstMatch)
        wait("the block shows the view picked") { self.read("Lost.md")?.contains("saved: stages") == true }
    }

    // MARK: Steps

    /// The names of the type's views, as its note orders them.
    private var order: [String] {
        (read(type)?.components(separatedBy: "\nviews:").last ?? "").components(separatedBy: "\n")
            .filter { $0.hasPrefix("    name: ") }.map { String($0.dropFirst(10)) }
    }

    private func openTypes() {
        app.buttons["Notes"].firstMatch.tap()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch)
        tap(app.buttons["Types"].firstMatch)
    }

    private func openType() {
        openTypes()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Trip'")).firstMatch)
    }

    /// Opens the plan and types on a line of its own at its end.
    private func startLine(_ words: String) throws {
        try open("open?path=Plan.md")
        XCTAssertTrue(app.buttons["Note actions"].firstMatch.waitForExistence(timeout: 8), "the note opens")
        let page = app.textViews.firstMatch
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        app.typeText("\n\n" + words)
    }
}
