import XCTest

/// Two ways Tauri picks notes that Native once left empty: a collection kept
/// in a note of its own, and a type others build on.
final class CollectionsFlowTests: KoreFlowTestCase {
    func testAReusableCollectionListsAndMakesItsNotes() throws {
        try write("---\nkore: tag\nproperties:\n  - key: shelf\n    name: Shelf\n    type: relation\n---\n", to: "tags/book.md")
        try write("# North shelf\n", to: "North shelf.md")
        try write("---\ntags: [book]\nshelf: \"[[North shelf]]\"\n---\n# Atlas of tides\n", to: "Atlas of tides.md")
        try write("---\ntags: [book]\n---\n# Loose pages\n", to: "Loose pages.md")
        try write("---\nkoreCollection: true\nkore:\n  collection:\n    version: 1\n    sources:\n      tags: [book]\n      relation:\n        key: shelf\n        target: \"[[North shelf]]\"\n      include: []\n      exclude: []\n    create:\n      tag: book\n      properties:\n        shelf: \"[[North shelf]]\"\n---\n# Reading\n", to: "Reading.md")
        try write("# Plan\n\n```collection\ncollection: Reading\n```\n\nThe end.\n", to: "Plan.md")
        launch(theme: scheme)
        try open("open?path=Plan.md")
        let card = app.descendants(matching: .any)["collection-embed"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the view is drawn")
        let atlas = app.buttons["Atlas of tides"].firstMatch
        XCTAssertTrue(atlas.waitForExistence(timeout: 10), "it lists the book on the shelf")
        XCTAssertFalse(app.buttons["Loose pages"].exists, "and not the one on none")
        shot("collection-reusable")

        tap(card.buttons["New"].firstMatch)
        let made = { () -> String? in
            (FileManager.default.enumerator(atPath: self.vault.path)?.compactMap { $0 as? String } ?? [])
                .first { $0.hasSuffix(".md") && ($0 as NSString).lastPathComponent.hasPrefix("Untitled") }
        }
        wait("New makes a note") { made() != nil }
        let text = read(made() ?? "") ?? ""
        XCTAssertTrue(text.contains("book") && text.contains("shelf: \"[[North shelf]]\""), "with what its notes start with: \(text)")
    }

    /// A block that names one of the type's saved views draws it, and a
    /// change made there goes to the view, not to the note's text.
    func testASavedViewIsShownInANoteAndChangedThere() throws {
        let note = "# Plan\n\n```collection\ntag: trip\nsaved: stages\n```\n\nThe end.\n"
        try write("---\nkore: tag\nproperties:\n  - key: stage\n    name: Stage\n    type: select\n    options: [Packed, Away]\nviews:\n  - id: every\n    name: Every trip\n    view: table\n  - id: stages\n    name: By stage\n    view: board\n    group: stage\n---\n", to: "tags/trip.md")
        try write("---\ntags: [trip]\nstage: Packed\n---\n# Fjord week\n", to: "Fjord week.md")
        try write(note, to: "Plan.md")
        launch(theme: scheme)
        try open("open?path=Plan.md")
        let card = app.descendants(matching: .any)["collection-embed"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the view is drawn")
        XCTAssertTrue(card.staticTexts["Packed"].firstMatch.waitForExistence(timeout: 10), "as the view's board")
        shot("collection-saved-view")

        tap(card.buttons["View options"].firstMatch)
        XCTAssertTrue(app.staticTexts["view.reach"].firstMatch.waitForExistence(timeout: 5), "the options say where a change shows")
        shot("collection-saved-options")
        tap(app.buttons["Layout"].firstMatch)
        tap(app.buttons["Grid"].firstMatch)
        app.buttons["Done"].firstMatch.tap()
        wait("the view changes in the type's note") { self.read("tags/trip.md")?.contains("name: By stage\n    view: grid") == true }
        XCTAssertEqual(read("Plan.md"), note, "the note stays as it was")
        XCTAssertTrue(app.staticTexts["Changed “By stage” wherever it shows"].firstMatch.waitForExistence(timeout: 5), "and it says how far it goes")
        shot("collection-saved-changed")
        app.buttons["Undo"].firstMatch.tap()
        wait("Undo gives the view back") { self.read("tags/trip.md")?.contains("name: By stage\n    view: board\n    group: stage") == true }

        tap(card.buttons["View options"].firstMatch)
        tap(app.buttons["view-keep"].firstMatch)
        wait("the block keeps the settings itself") { self.read("Plan.md")?.contains("saved:") == false && self.read("Plan.md")?.contains("view: board") == true }
    }

    func testATypeListsTheOnesThatBuildOnIt() throws {
        try write("---\nkore: tag\n---\n", to: "tags/vessel.md")
        try write("---\nkore: tag\nextends: [vessel]\n---\n", to: "tags/tug.md")
        try write("---\ntags: [vessel]\n---\n# Plain hull\n", to: "Plain hull.md")
        try write("---\ntags: [tug]\n---\n# Harbour tug\n", to: "Harbour tug.md")
        launch(theme: scheme)
        app.buttons["Notes"].firstMatch.tap()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch)
        tap(app.buttons["Types"].firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Vessel'")).firstMatch)
        func note(_ title: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch }
        XCTAssertTrue(note("Plain hull").waitForExistence(timeout: 10), "its own note")
        XCTAssertTrue(note("Harbour tug").waitForExistence(timeout: 5), "and the one of a type that builds on it")
        shot("type-inherited")

        tap(app.buttons["View options"].firstMatch)
        flip("Only #vessel", to: true)
        shot("type-own-only")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(note("Harbour tug").waitForNonExistence(timeout: 5), "its own alone, when asked")
        XCTAssertTrue(note("Plain hull").exists)
    }
}
