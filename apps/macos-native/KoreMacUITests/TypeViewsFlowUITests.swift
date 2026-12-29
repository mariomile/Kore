import XCTest

/// A type's views on the real app: put in a note from "/", changed there,
/// named and ordered on the type's page, shown in a note and found by search.
/// Each flow leaves the seeded type able to run again.
final class TypeViewsFlowUITests: KoreFlowTestCase {
    private let type = "tags/flowplan.md"

    func testTheSlashMenuShowsATypesViewsAndPutsOneInTheNote() {
        let app = launch(), note = "Views slash flow.md"
        writeAtTheEnd(app, of: "Views slash flow", "/flowplan")
        let cards = app.descendants(matching: .any).matching(identifier: "slash.view")
        XCTAssertTrue(comesTrue { cards.count == 3 }, "all its notes, then its two views: \(cards.count)")
        shot(app, "views-slash")
        cards.matching(NSPredicate(format: "label CONTAINS 'By stage' OR value CONTAINS 'By stage'")).firstMatch.click()
        XCTAssertTrue(comesTrue { noteText(note).contains("tag: flowplan\nsaved: board") }, noteText(note))
        let card = element(app, "embed.collection")
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the note shows it")
        XCTAssertTrue(card.staticTexts["Next"].firstMatch.waitForExistence(timeout: 10), "as the view's board")
        shot(app, "views-block")

        named(app, "View options").click()
        XCTAssertTrue(element(app, "view.reach").waitForExistence(timeout: 5), "the options say where a change shows")
        shot(app, "views-block-options")
        layout(app, "Grid").click()
        XCTAssertTrue(comesTrue { noteText(type).contains("name: By stage\n    view: grid") }, noteText(type))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(named(app, "Changed “By stage” wherever it shows").waitForExistence(timeout: 5), "and once it is done")
        app.buttons["Undo"].firstMatch.click()
        XCTAssertTrue(comesTrue { noteText(type).contains("name: By stage\n    view: board") }, noteText(type))

        // Undo wrote the type's note, and the card is made again from it.
        let more = card.descendants(matching: .any).matching(NSPredicate(format: "label == 'More' OR title == 'More'")).firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10), "the card is back")
        pick(app, "Change only here", from: more)
        XCTAssertTrue(comesTrue { !noteText(note).contains("saved:") && noteText(note).contains("view: board") }, noteText(note))
        XCTAssertTrue(named(app, "Only here").waitForExistence(timeout: 5), "the block says so")
        shot(app, "views-block-only-here")
    }

    func testANewViewMadeInANoteAsksForItsName() {
        let app = launch(), before = noteText(type)
        writeAtTheEnd(app, of: "Views new flow", "/flowplan")
        let row = named(app, "New view of Flowplan")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the menu offers a new view")
        row.click()
        let name = element(app, "view.name")
        XCTAssertTrue(name.waitForExistence(timeout: 10), "its options open on its name")
        shot(app, "views-new-named")
        app.typeText("Flowurgent\r")
        XCTAssertTrue(comesTrue { noteText(type).contains("name: Flowurgent") }, noteText(type))
        app.typeKey(.escape, modifierFlags: [])

        // From the type's page: out again, and back as it was.
        openType(app)
        let tab = tab(app, "Flowurgent")
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "the type has it as a tab")
        tab.rightClick()
        app.menuItems["Delete the “Flowurgent” view"].firstMatch.click()
        XCTAssertTrue(comesTrue { noteText(type) == before }, noteText(type))
        quickOpen(app, "Views new flow")
        XCTAssertTrue(named(app, "This view was deleted").waitForExistence(timeout: 10), "its block says what happened")
        XCTAssertTrue(named(app, "Choose a view").exists)
        shot(app, "views-deleted")
    }

    func testTheFirstTabIsTheOneTheTypeOpensOn() {
        let app = launch()
        openType(app)
        let every = tab(app, "Every plan"), board = tab(app, "By stage")
        XCTAssertTrue(board.waitForExistence(timeout: 10))
        XCTAssertLessThan(every.frame.minX, board.frame.minX)
        shot(app, "views-tabs")
        let middle = CGVector(dx: 0.5, dy: 0.5)
        drag(from: board.coordinate(withNormalizedOffset: middle), to: every.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)))
        XCTAssertTrue(named(app, "Flowplan now opens on “By stage”").waitForExistence(timeout: 5), "it says what the order does")
        XCTAssertTrue(comesTrue { order == ["By stage", "Every plan"] }, noteText(type))
        shot(app, "views-tabs-moved")
        app.buttons["Undo"].firstMatch.click()
        XCTAssertTrue(comesTrue { order == ["Every plan", "By stage"] }, noteText(type))

        // The file is written before the tabs have slid back: a click on one that still moves is lost.
        XCTAssertTrue(comesTrue { every.frame.minX < board.frame.minX }, "the tabs stand in the old order")
        sleep(1)
        board.doubleClick()
        shot(app, "views-tab-double-click")
        XCTAssertTrue(element(app, "type.view.name").waitForExistence(timeout: 5), "a double click names a tab")
        app.typeKey("a", modifierFlags: .command)
        app.typeText("By step\r")
        XCTAssertTrue(comesTrue { order == ["Every plan", "By step"] }, noteText(type))
        XCTAssertTrue(tab(app, "By step").waitForExistence(timeout: 5), "the tab has its new name")
        tab(app, "By step").doubleClick()
        XCTAssertTrue(element(app, "type.view.name").waitForExistence(timeout: 5), "and takes another")
        app.typeKey("a", modifierFlags: .command)
        app.typeText("By stage\r")
        XCTAssertTrue(comesTrue { order == ["Every plan", "By stage"] }, noteText(type))
    }

    func testAViewIsShownInANoteAndFoundBySearch() {
        let app = launch(), note = "Views target flow.md"
        openType(app)
        tab(app, "By stage").click()
        pick(app, "Show in a note…", from: named(app, "More"))
        let search = element(app, "show.search")
        XCTAssertTrue(search.waitForExistence(timeout: 10), "it asks for the note")
        shot(app, "views-show")
        search.click()
        app.typeText("Views target flow")
        let target = app.descendants(matching: .any).matching(identifier: "show.note").matching(NSPredicate(format: "label == 'Views target flow'")).firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 10), "the words find it")
        target.click()
        XCTAssertTrue(comesTrue { noteText(note).contains("tag: flowplan\nsaved: board") }, noteText(note))
        XCTAssertTrue(named(app, "Added to Views target flow").waitForExistence(timeout: 5))

        quickOpen(app, "Every plan")
        XCTAssertTrue(tab(app, "Every plan").waitForExistence(timeout: 10), "⌘K opens a view by its name")

        // The same in dark, for the eye.
        app.terminate()
        let dark = launch(["-kore.mac.theme", "midnight"])
        openType(dark)
        XCTAssertTrue(tab(dark, "By stage").waitForExistence(timeout: 10))
        shot(dark, "views-tabs-dark")
        quickOpen(dark, "Views target flow")
        XCTAssertTrue(element(dark, "embed.collection").waitForExistence(timeout: 10))
        shot(dark, "views-block-dark")
    }

    func testABlockOfATypeThatIsGoneKeepsItsNotes() {
        let app = launch()
        quickOpen(app, "Views gone flow")
        XCTAssertTrue(named(app, "No longer a type").waitForExistence(timeout: 20))
        XCTAssertTrue(element(app, "embed.collection").staticTexts["Goneflow note"].firstMatch.exists, "with the notes that keep the tag")
        shot(app, "views-type-gone")
    }

    // MARK: Steps

    /// The names of the type's views, as its note orders them.
    private var order: [String] {
        (noteText(type).components(separatedBy: "\nviews:").last ?? "").components(separatedBy: "\n")
            .filter { $0.hasPrefix("    name: ") }.map { String($0.dropFirst(10)) }
    }

    private func openType(_ app: XCUIApplication) {
        let row = element(app, "sidebar.type.flowplan")
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the sidebar lists the type")
        revealInSidebar(app, row)
        row.click()
    }

    private func tab(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'type.view.'"))
            .containing(NSPredicate(format: "label == %@ OR value == %@", name, name)).firstMatch
    }

    private func layout(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        element(app, "view.options").buttons.matching(NSPredicate(format: "label == %@ OR title == %@", name, name)).firstMatch
    }

    private func writeAtTheEnd(_ app: XCUIApplication, of note: String, _ words: String) {
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, note)
        XCTAssertTrue(holding(app, "Before the view.").waitForExistence(timeout: 20), "the note opens")
        app.textViews.firstMatch.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("\r\r" + words)
        sleep(1)
    }
}
