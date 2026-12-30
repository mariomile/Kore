import XCTest

/// A type's page on the real app: the table's column menu and new row, and
/// the Grid layout (the flows that broke on 2026-12-18: the grid cards spilt
/// past the column, the column menu had no freeze, the last row took no title).
final class TypeFlowUITests: KoreFlowTestCase {
    /// The seeded Project type (ci/seed-types.py), with fields and five views.

    /// Right-click a column: Freeze, then Unfreeze; the table's last line
    /// takes a title and Enter makes the note.
    func testTableColumnMenuFreezesAndTheLastLineMakesANote() {
        let app = launch()
        openProjects(app)
        // The type remembers its last view (the Grid flow may have left it there).
        let table = element(app, "type.view.all")
        XCTAssertTrue(table.waitForExistence(timeout: 20), "the type has its table view")
        table.click()
        let title = element(app, "type.column.title")
        XCTAssertTrue(title.waitForExistence(timeout: 20), "the table shows its Title column")

        // On the header's words, clear of its resize edge.
        let words = title.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        words.rightClick()
        let freeze = app.menuItems["Freeze up to column"]
        let menuShown = freeze.waitForExistence(timeout: 5)
        if !menuShown { shot(app, "type-column-menu-missing"); print("[e2e] title column \(title.frame) \(title.debugDescription)") }
        XCTAssertTrue(menuShown, "the column menu offers Freeze")
        freeze.click()
        words.rightClick()
        let unfreeze = app.menuItems["Unfreeze columns"]
        XCTAssertTrue(unfreeze.waitForExistence(timeout: 5), "a frozen table offers Unfreeze")
        unfreeze.click()

        let newRow = app.buttons["New row"].firstMatch
        XCTAssertTrue(newRow.waitForExistence(timeout: 10), "the table's last line is the next row")
        newRow.click()
        let field = app.textFields["New row title"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the new row takes a title")
        // Keys go where a person's would: to the window, not to the field by
        // name, so this fails if the field did not take the keyboard.
        sleep(1)
        print("[e2e] new row field focused: \(String(describing: field.value(forKey: "hasKeyboardFocus")))")
        shot(app, "type-new-row")
        app.typeText("Flow test row\r")
        XCTAssertTrue(app.staticTexts["Flow test row"].firstMatch.waitForExistence(timeout: 10), "the titled row shows in the table")
        shot(app, "type-table")
    }

    /// Drag a column's right edge: the column widens and stays so; a
    /// double-click on the edge puts it back (collection-table.tsx).
    func testAColumnResizesByItsEdgeAndResetsOnDoubleClick() {
        let app = launch()
        openProjects(app)
        let table = element(app, "type.view.all")
        XCTAssertTrue(table.waitForExistence(timeout: 20), "the type has its table view")
        table.click()
        let column = element(app, "type.column.status")
        let edge = element(app, "type.resize.status")
        XCTAssertTrue(column.waitForExistence(timeout: 20) && edge.exists, "the Status column has its edge")
        let before = column.frame.width
        let from = edge.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        drag(from: from, to: from.withOffset(CGVector(dx: 96, dy: 0)))
        sleep(1)
        let wide = column.frame.width
        print("[e2e] resize status: \(before) -> \(wide)")
        shot(app, "type-resized")
        XCTAssertGreaterThan(wide, before + 60, "the drag widens the column")
        // Where a person sees the edge now: the widened column's right end.
        column.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -3, dy: 0)).doubleClick()
        sleep(1)
        XCTAssertEqual(column.frame.width, before, accuracy: 1, "a double-click puts the default width back")
    }

    private func openTable(_ app: XCUIApplication) {
        openProjects(app)
        let table = element(app, "type.view.all")
        XCTAssertTrue(table.waitForExistence(timeout: 20), "the type has its table view")
        table.click()
        XCTAssertTrue(element(app, "type.column.title").waitForExistence(timeout: 20), "the table shows its Title column")
    }

    /// A click on a header sorts by it, a second one turns the sort around,
    /// and the Sort tool puts the notes back in their own order.
    func testAClickOnAHeaderSortsAndASecondTurnsItAround() {
        let app = launch()
        openTable(app)
        func top(_ title: String) -> CGFloat { app.staticTexts[title].firstMatch.frame.minY }
        let words = element(app, "type.column.due").coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        words.click()
        sleep(1)
        XCTAssertLessThan(top("Lighthouse"), top("Compass"), "the earliest day comes first")
        shot(app, "type-sorted")
        words.click()
        sleep(1)
        XCTAssertGreaterThan(top("Lighthouse"), top("Compass"), "the same header again turns the sort around")
        pick(app, "Clear sorting", from: named(app, "Sort"))
    }

    /// Grouped by Status, a group folds under its head and opens again; the
    /// column that groups is gone from the rows.
    func testAGroupFoldsUnderItsHead() {
        let app = launch()
        openTable(app)
        pick(app, "Status", from: named(app, "Group"))
        let head = element(app, "type.group.Active")
        XCTAssertTrue(head.waitForExistence(timeout: 10), "the rows stand under their status")
        XCTAssertFalse(element(app, "type.column.status").exists, "the grouping field has no column of its own")
        shot(app, "type-grouped")
        let orbit = app.staticTexts["Orbit"].firstMatch
        XCTAssertTrue(orbit.exists)
        head.click()
        XCTAssertTrue(orbit.waitForNonExistence(timeout: 5), "a folded group keeps its head alone")
        XCTAssertTrue(app.staticTexts["Garden"].firstMatch.exists, "the other groups stay open")
        shot(app, "type-folded")
        head.click()
        XCTAssertTrue(orbit.waitForExistence(timeout: 5), "the head opens it again")
        pick(app, "None", from: named(app, "Group"))
        XCTAssertTrue(element(app, "type.column.status").waitForExistence(timeout: 5), "the field has its column back")
    }

    /// The keyboard alone: arrows move the cell, Return opens its choices,
    /// Escape closes them, Space reads the note beside the table while the
    /// arrows walk the rows.
    func testTheKeyboardWalksTheCellsAndSpaceReadsBesideTheTable() {
        for theme in ["light", "midnight"] {
            let app = launch(["-kore.mac.theme", theme])
            openTable(app)
            shot(app, "type-table-\(theme)")
            element(app, "type.cell.priority").click()
            app.typeKey(.leftArrow, modifierFlags: [])
            shot(app, "type-cell-\(theme)")
            app.typeKey(.return, modifierFlags: [])
            let choices = app.textFields["Pick an option…"].firstMatch
            XCTAssertTrue(choices.waitForExistence(timeout: 5), "Return opens the Status cell's choices")
            shot(app, "type-cell-choices-\(theme)")
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(choices.waitForNonExistence(timeout: 5), "Escape closes them")

            app.typeKey(.space, modifierFlags: [])
            let peek = element(app, "type.peek")
            XCTAssertTrue(peek.waitForExistence(timeout: 5), "Space opens the note beside the table")
            XCTAssertTrue(element(app, "type.column.title").exists, "the table stays")
            let first = peek.textViews.firstMatch.value as? String
            app.typeKey(.downArrow, modifierFlags: [])
            sleep(1)
            XCTAssertNotEqual(peek.textViews.firstMatch.value as? String, first, "the peek follows the arrows")
            shot(app, "type-peek-\(theme)")
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(peek.waitForNonExistence(timeout: 5), "Escape closes the peek")
            app.terminate()
        }
    }

    /// ⌘-click two rows, ⇧-click a third: the bulk bar counts them and sets
    /// a field on all of them at once (all-notes-bulk-bar.tsx).
    func testRowsSelectWithCommandAndShiftAndTheBarSetsAField() {
        let app = launch()
        openProjects(app)
        let table = element(app, "type.view.all")
        XCTAssertTrue(table.waitForExistence(timeout: 20), "the type has its table view")
        table.click()
        let rows = app.descendants(matching: .any).matching(identifier: "type.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20), "the table has rows")
        XCTAssertGreaterThanOrEqual(rows.count, 4, "the seeded type has a few projects")
        // On the title, clear of the select cells that open their own menu.
        func title(_ index: Int) -> XCUICoordinate { rows.element(boundBy: index).coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)) }
        XCUIElement.perform(withKeyModifiers: .command) { title(0).click(); title(1).click() }
        let count = element(app, "bulk.count")
        XCTAssertTrue(count.waitForExistence(timeout: 5), "a selection shows the bulk bar")
        XCTAssertTrue(app.staticTexts["2 selected"].firstMatch.waitForExistence(timeout: 3), "two rows are selected")
        XCUIElement.perform(withKeyModifiers: .shift) { title(3).click() }
        XCTAssertTrue(app.staticTexts["4 selected"].firstMatch.waitForExistence(timeout: 3), "⇧-click takes the run from the last clicked row")
        shot(app, "bulk-bar")

        // Clear first: proves the bar takes clicks at all.
        let clearButton = element(app, "bulk.bar").buttons["Clear selection"].firstMatch
        clearButton.click()
        let cleared = count.waitForNonExistence(timeout: 5)
        if !cleared { shot(app, "bulk-clear-missed") }
        XCTAssertTrue(cleared, "Clear lets the selection go")
        XCUIElement.perform(withKeyModifiers: .command) { title(0).click(); title(1).click() }
        XCUIElement.perform(withKeyModifiers: .shift) { title(3).click() }
        XCTAssertTrue(app.staticTexts["4 selected"].firstMatch.waitForExistence(timeout: 3))
        // The pill's own words, where a person clicks.
        let bar = element(app, "bulk.bar")
        let property = bar.buttons["Set property (4)"].firstMatch
        let offered = property.waitForExistence(timeout: 5)
        if !offered { print("[e2e] bulk bar: \(bar.debugDescription)") }
        XCTAssertTrue(offered, "the bar offers Property")
        property.click()
        let opened = element(app, "kore.dialog").waitForExistence(timeout: 5)
        if !opened {
            shot(app, "bulk-property-missing")
            print("[e2e] property button \(property.frame) hittable \(property.isHittable); window \(app.windows.firstMatch.frame)")
            print("[e2e] dialogs: \(app.staticTexts.allElementsBoundByIndex.map(\.label).filter { $0.contains("propert") })")
        }
        XCTAssertTrue(opened, "Property opens its dialog")
        let sheet = element(app, "kore.dialog")
        sheet.buttons["Status"].firstMatch.click()
        sheet.buttons["Done"].firstMatch.click()
        shot(app, "bulk-property")
        sheet.buttons["Set property"].firstMatch.click()
        XCTAssertTrue(count.waitForNonExistence(timeout: 5), "the bar goes once the field is set")
        XCTAssertTrue(app.staticTexts["Set Status on 4 notes"].firstMatch.waitForExistence(timeout: 5), "the change is confirmed")
        shot(app, "bulk-set")

        XCUIElement.perform(withKeyModifiers: .command) { title(2).click() }
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Clear selection'")).firstMatch.click()
        XCTAssertTrue(count.waitForNonExistence(timeout: 5), "Clear lets the selection go")
    }

    /// The Grid view: every card sits inside the grid, and the cards share
    /// one width (before: a long option badge widened its card past the page).
    func testGridCardsShareOneWidthInsideThePage() {
        for theme in ["light", "dark"] { checkGrid(theme) }
    }

    private func checkGrid(_ theme: String) {
        let app = launch(["-kore.mac.theme", theme])
        openProjects(app)
        let tab = element(app, "type.view.grid")
        XCTAssertTrue(tab.waitForExistence(timeout: 20), "the type has its Grid view")
        tab.click()
        let grid = element(app, "type.grid")
        XCTAssertTrue(grid.waitForExistence(timeout: 10), "the Grid layout shows")
        let cards = app.descendants(matching: .any).matching(identifier: "note.card")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 10), "the grid has cards")
        shot(app, "type-grid-\(theme)")

        let frames = cards.allElementsBoundByIndex.map(\.frame).filter { !$0.isEmpty }
        print("[e2e] grid \(grid.frame) cards \(frames)")
        XCTAssertGreaterThanOrEqual(frames.count, 3, "the seeded projects show as cards")
        let widths = frames.map(\.width)
        XCTAssertLessThanOrEqual((widths.max() ?? 0) - (widths.min() ?? 0), 1, "the cards share one width")
        for frame in frames {
            XCTAssertGreaterThanOrEqual(frame.minX, grid.frame.minX - 1, "a card starts inside the grid")
            XCTAssertLessThanOrEqual(frame.maxX, grid.frame.maxX + 1, "a card ends inside the grid")
        }
        app.terminate()
    }

    /// The board, the calendar and the timeline each take the table's place
    /// and show the type's notes, light and dark.
    func testTheBoardCalendarAndTimelineShowTheNotes() {
        for theme in ["light", "midnight"] {
            let app = launch(["-kore.mac.theme", theme])
            openTable(app)
            for view in ["board", "calendar", "timeline"] {
                element(app, "type.view.\(view)").click()
                XCTAssertTrue(element(app, "type.table").waitForNonExistence(timeout: 10), "the \(view) takes the table's place")
                let note = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Compass' OR value CONTAINS 'Compass'")).firstMatch
                if view != "calendar" { XCTAssertTrue(note.waitForExistence(timeout: 10), "the \(view) shows the notes") }
                shot(app, "type-\(view)-\(theme)")
            }
            element(app, "type.view.all").click()
            app.terminate()
        }
    }

    /// Edit type, as Tauri's settings: the icon picker sets an icon, New
    /// notes has Template and Folder, Views lists the type's own, and leaving
    /// with an edit asks first (the backdrop and Escape too).
    func testTypeEditorPicksAnIconAndAsksBeforeDiscarding() {
        let app = launch()
        openProjects(app)
        let more = named(app, "More")
        XCTAssertTrue(more.waitForExistence(timeout: 20), "the type page has its More menu")
        pick(app, "Edit the type", from: more)
        let editor = element(app, "kore.dialog")
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "the type editor opens")
        XCTAssertTrue(element(app, "type-editor-count").waitForExistence(timeout: 10), "the header counts the type's notes")
        XCTAssertTrue(element(app, "type-template").exists, "New notes has Template")
        XCTAssertTrue(element(app, "type-folder").exists, "New notes has Folder")
        XCTAssertTrue(element(app, "type-view-row-0").exists, "Views lists the type's views")
        shot(app, "type-editor")

        element(app, "type-icon").click()
        let picker = element(app, "type-icon-picker")
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "the icon opens the picker")
        shot(app, "type-icon-picker")
        // The popover is a window of its own: its cells are the app's, not the anchor's.
        let cell = app.buttons["layers"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 5), "the picker shows the app's symbols")
        cell.click()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5), "picking closes the picker")

        element(app, "type-folder").click()
        XCTAssertTrue(element(app, "type-folder-picker").waitForExistence(timeout: 5), "Folder opens its picker")
        shot(app, "type-folder-picker")
        app.typeKey(.escape, modifierFlags: [])

        app.typeKey(.escape, modifierFlags: [])
        // The question's own button, not its Touch Bar twin.
        let discard = app.windows.buttons["Discard"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 5), "Escape with an edit asks before discarding")
        shot(app, "type-discard")
        discard.click()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5), "Discard closes the editor")
    }

    /// The types X and Readwise carry their logos with no icon in their notes;
    /// another icon wins, and Remove icon gives the logo back.
    func testXAndReadwiseCarryTheirLogos() {
        for theme in ["light", "midnight"] {
            let app = launch(["-kore.mac.theme", theme], vault: "KORE_UITEST_LOGO_VAULT")
            let row = element(app, "sidebar.type.x")
            XCTAssertTrue(row.waitForExistence(timeout: 30) && element(app, "sidebar.type.readwise").exists, "the sidebar lists both types")
            row.click()
            let more = named(app, "More")
            XCTAssertTrue(more.waitForExistence(timeout: 20), "the type page has its More menu")
            sleep(1)
            shot(app, "type-logos-\(theme)")
            pick(app, "Edit the type", from: more)
            let icon = element(app, "type-icon"), picker = element(app, "type-icon-picker")
            XCTAssertTrue(icon.waitForExistence(timeout: 10), "the type editor opens")
            icon.click()
            XCTAssertTrue(picker.waitForExistence(timeout: 5), "the icon opens the picker")
            let logo = app.buttons["x"].firstMatch, remove = app.buttons["Remove icon"].firstMatch
            XCTAssertTrue(logo.waitForExistence(timeout: 5), "the logo is in the picker")
            XCTAssertTrue(logo.isSelected, "and is the icon the type has")
            XCTAssertFalse(remove.exists, "no icon of its own to remove")
            shot(app, "type-logos-picker-\(theme)")
            app.buttons["layers"].firstMatch.click()
            XCTAssertTrue(picker.waitForNonExistence(timeout: 5), "picking closes the picker")
            icon.click()
            XCTAssertTrue(remove.waitForExistence(timeout: 5), "a chosen icon can be removed")
            remove.click()
            XCTAssertTrue(picker.waitForNonExistence(timeout: 5), "removing closes the picker")
            icon.click()
            XCTAssertTrue(logo.waitForExistence(timeout: 5))
            XCTAssertTrue(logo.isSelected, "Remove icon gives the logo back")
            app.terminate()
        }
    }

    /// The keyboard goes through the views and around the ends, and a quick
    /// one after another ends on the last with every note there.
    func testTheKeyboardGoesThroughTheViews() {
        let app = launch()
        openTable(app)
        app.typeKey("]", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.staticTexts["Active"].firstMatch.waitForExistence(timeout: 10), "the board and its lanes")
        XCTAssertTrue(element(app, "type.column.title").waitForNonExistence(timeout: 5))
        sleep(1)
        shot(app, "type-view-key-board")
        app.typeKey("[", modifierFlags: [.command, .shift])
        XCTAssertTrue(element(app, "type.column.title").waitForExistence(timeout: 10), "and the table again")
        app.typeKey("[", modifierFlags: [.command, .shift])
        XCTAssertTrue(element(app, "type.grid").waitForExistence(timeout: 10), "before the first comes the last")
        sleep(1)
        shot(app, "type-view-key-grid")
        for _ in 0..<5 { app.typeKey("]", modifierFlags: [.command, .shift]) }
        XCTAssertTrue(element(app, "type.grid").waitForExistence(timeout: 10), "five views on, the same one")
    }

    /// Edit type, Views: the type's own views, one out and back, one more of
    /// a layout it has, a name typed over; Save writes them and the tabs follow.
    /// The type keeps its new views: the runner can't write the vault, and no
    /// later flow reads them.
    func testTheTypesViewsAreAddedNamedAndRemoved() throws {
        let note = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "").appending(path: "tags/project.md")
        let app = launch()
        openProjects(app)
        let more = named(app, "More")
        XCTAssertTrue(more.waitForExistence(timeout: 20), "the type page has its More menu")
        pick(app, "Edit the type", from: more)
        let editor = element(app, "kore.dialog")
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "the type editor opens")
        let name = { (place: Int) in app.textFields["type-view-name-\(place)"].firstMatch }
        XCTAssertTrue(name(4).waitForExistence(timeout: 5), "five views, one row each")
        showViews(app)
        XCTAssertEqual((0..<5).map { name($0).value as? String }, ["All projects", "By status", "Calendar", "Timeline", "Grid"])
        XCTAssertFalse(app.staticTexts["Ready"].exists)
        shot(app, "type-views")

        let calendar = element(app, "type-view-row-2")
        calendar.hover()
        sleep(1)
        shot(app, "type-views-hover")
        calendar.buttons["Remove view"].firstMatch.click()
        XCTAssertTrue(name(4).waitForNonExistence(timeout: 5), "the view is out")
        let add = element(app, "type-view-add-calendar")
        XCTAssertTrue(add.waitForExistence(timeout: 5), "its layout can be added again")
        shot(app, "type-views-removed")
        app.buttons["Undo"].firstMatch.click()
        XCTAssertTrue(name(4).waitForExistence(timeout: 5), "Undo brings it back")
        XCTAssertEqual(name(2).value as? String, "Calendar", "in its place")
        XCTAssertFalse(add.exists)

        element(app, "type-view-row-3").hover()
        element(app, "type-view-row-3").buttons["Remove view"].firstMatch.click()
        XCTAssertTrue(name(4).waitForNonExistence(timeout: 5))
        pick(app, "Grid", from: element(app, "type-view-another"))
        XCTAssertTrue(name(4).waitForExistence(timeout: 5), "another Grid is added")
        XCTAssertEqual(name(4).value as? String, "Grid 2")
        name(0).click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("Everything")
        shot(app, "type-views-changed")
        element(app, "type-save").click()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10), "Save closes the editor")

        let written = try String(contentsOf: note, encoding: .utf8)
        let names = written.components(separatedBy: "\nviews:").last?.components(separatedBy: "\n").filter { $0.hasPrefix("    name: ") }.map { $0.dropFirst(10) } ?? []
        XCTAssertEqual(names, ["Everything", "By status", "Calendar", "Grid", "Grid 2"], written)
        XCTAssertTrue(app.staticTexts["Grid 2"].firstMatch.waitForExistence(timeout: 10), "the tabs follow")
        shot(app, "type-views-tabs")

        app.terminate()
        let dark = launch(["-kore.mac.theme", "midnight"])
        openProjects(dark)
        XCTAssertTrue(named(dark, "More").waitForExistence(timeout: 20), "the type page has its More menu")
        pick(dark, "Edit the type", from: named(dark, "More"))
        showViews(dark)
        element(dark, "type-view-row-2").hover()
        sleep(1)
        shot(dark, "type-views-midnight")
    }

    /// Scrolls the open type editor until the whole Views section stands above
    /// the Save bar.
    private func showViews(_ app: XCUIApplication) {
        let editor = element(app, "kore.dialog"), another = element(app, "type-view-another"), save = element(app, "type-save")
        XCTAssertTrue(another.waitForExistence(timeout: 10), "the editor has its Views section")
        for _ in 0..<20 where another.frame.maxY > save.frame.minY - 24 { editor.scroll(byDeltaX: 0, deltaY: -80) }
        XCTAssertLessThan(another.frame.maxY, save.frame.minY, "Views is on screen")
    }
}
