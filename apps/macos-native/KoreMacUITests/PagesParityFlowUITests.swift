import XCTest

/// Pages Tauri has and no other flow opens: the shortcuts, the graph, the
/// Library, the browser; templates, a type as CSV, the task views and how
/// dates are written.
final class PagesParityFlowUITests: KoreBlockFlowTestCase {
    private func field(_ app: XCUIApplication, _ placeholder: String) -> XCUIElement {
        app.textFields.matching(NSPredicate(format: "placeholderValue == %@", placeholder)).firstMatch
    }

    func testTheShortcutsAreListedAndSearched() {
        let app = launch()
        menu(app, "Keyboard Shortcuts")
        XCTAssertTrue(named(app, "Reopen closed tab").waitForExistence(timeout: 10), "every key is listed")
        shot(app, "shortcuts")
        let search = app.textFields["Find a shortcut"].firstMatch
        search.click()
        search.typeText("quick entry")
        XCTAssertTrue(named(app, "Reopen closed tab").waitForNonExistence(timeout: 5), "a word narrows them")
        XCTAssertTrue(named(app, "Quick Entry, from anywhere").exists, "to the ones that hold it")
        search.typeText(" zzz")
        XCTAssertTrue(named(app, "No shortcut with these words.").waitForExistence(timeout: 5), "or says there is none")
        named(app, "Close").click()
        XCTAssertTrue(search.waitForNonExistence(timeout: 5), "Close closes it")
    }

    func testTheGraphCountsNotesAndDays() throws {
        let app = launch()
        menu(app, "Graph")
        let count = app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@ OR value MATCHES %@", Self.graphCount, Self.graphCount)).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 30), "the map says how many notes and links it holds")
        func words() -> String { count.exists ? count.label + ((count.value as? String) ?? "") : "" }
        let before = words()
        let daily = try option(app, "Daily notes")
        daily.click()
        XCTAssertTrue(comesTrue { !words().isEmpty && words() != before }, "Daily notes changes what is on the map: \(before)")
        shot(app, "graph-days")
        let days = words()
        daily.click()
        XCTAssertTrue(comesTrue { words() == before }, "and a second click puts it back: \(before), then \(days)")
    }

    /// A switch of the Graph's View options, opened.
    private func option(_ app: XCUIApplication, _ name: String) throws -> XCUIElement {
        element(app, "graph.options").click()
        let words = app.popovers.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR title == %@ OR value == %@", name, name, name)).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 10), "View options has \(name)")
        // The words don't turn it, the switch in their row does.
        let row = words.frame.midY
        let knob = app.popovers.descendants(matching: .any).matching(NSPredicate(format: "elementType IN %@",
            [XCUIElement.ElementType.switch.rawValue, XCUIElement.ElementType.checkBox.rawValue])).allElementsBoundByIndex.first { abs($0.frame.midY - row) < 8 }
        return try XCTUnwrap(knob, "\(name) has its switch")
    }

    private static let graphCount = "[0-9.,]+ notes, [0-9.,]+ links?"

    /// Chainflow one links to two, which links to three.
    func testTheLocalGraphReachesTwoSteps() throws {
        let app = launch()
        quickOpen(app, "Chainflow one")
        _ = editor(app, holding: "[[Chainflow two]]")
        element(app, "page.more").click()
        app.popovers.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Graph'")).firstMatch.click()
        func dot(_ note: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: "graph.dot").matching(NSPredicate(format: "label BEGINSWITH %@", note)).firstMatch
        }
        XCTAssertTrue(dot("Chainflow two").waitForExistence(timeout: 15), "the note it links to is on the map beside it")
        XCTAssertFalse(dot("Chainflow three").exists, "and the one after it is not")
        let two = try option(app, "Two steps")
        two.click()
        // The notes a step further are small dots with no name: the header counts them.
        let further = holding(app, "1 more at two steps")
        XCTAssertTrue(further.waitForExistence(timeout: 10), "two steps reach the note after it")
        shot(app, "local-graph")
        two.click()
        XCTAssertTrue(further.waitForNonExistence(timeout: 10), "and one step leaves it out again")
        app.typeKey(.escape, modifierFlags: [])
        element(app, "graph.whole").click()
        XCTAssertTrue(element(app, "graph.legend").waitForExistence(timeout: 15), "Whole vault opens the map")
    }

    func testTheLibraryReadsAnAgentsSkill() throws {
        guard ProcessInfo.processInfo.environment["KORE_UITEST_LIBRARY"] != nil else { throw XCTSkip("only on CI: the Library is this Mac's own") }
        // The Library is hidden until someone asks for it.
        let app = launch(["-kore.mac.hiddenSidebarItems", "()"])
        if !named(app, "Gemini").waitForExistence(timeout: 20) { named(app, "Library").click() }
        let gemini = named(app, "Gemini")
        XCTAssertTrue(gemini.waitForExistence(timeout: 10), "the Library lists Gemini")
        revealInSidebar(app, gemini)
        gemini.click()
        // Another agent's skills can be open too: Gemini's are the first under its row.
        let folders = app.buttons.matching(NSPredicate(format: "label == 'skills'"))
        func own() -> XCUIElement? {
            let top = gemini.frame.minY
            return folders.allElementsBoundByIndex.filter { $0.frame.minY > top }.min { $0.frame.minY < $1.frame.minY }
        }
        XCTAssertTrue(comesTrue { own() != nil }, "the Library lists Gemini's skills")
        revealInSidebar(app, try XCTUnwrap(own()))
        try XCTUnwrap(own()).click()
        let skill = named(app, "tide-tables")
        XCTAssertTrue(skill.waitForExistence(timeout: 10), "the Library lists tide-tables")
        revealInSidebar(app, skill)
        skill.click()
        // The folder and its SKILL.md go by one name: the file is the lower row.
        let rows = app.buttons.matching(NSPredicate(format: "label == 'tide-tables'"))
        XCTAssertTrue(comesTrue { rows.count == 2 }, "the skill's folder shows its file")
        let file = try XCTUnwrap(rows.allElementsBoundByIndex.max { $0.frame.minY < $1.frame.minY })
        revealInSidebar(app, file)
        file.click()
        XCTAssertTrue(named(app, "Read-only").waitForExistence(timeout: 10), "a file of the Library is only read")
        XCTAssertTrue(holding(app, "description: When the harbour asks for the tides").exists, "with the lines that decide when it runs")
        XCTAssertTrue(holding(app, "High water comes first.").waitForExistence(timeout: 10), "and its words")
        shot(app, "library-skill")
    }

    func testALinkOpensInTheBrowserAndThePageIsClipped() throws {
        let app = launch()
        quickOpen(app, "Browserflow note")
        let note = editor(app, holding: "tide page")
        start(of: "tide page", app, in: note).click()
        let address = field(app, "Search or enter address")
        XCTAssertTrue(address.waitForExistence(timeout: 20), "a link in a note opens in Kore")
        XCTAssertTrue(holding(app, "Tideflow page, served here.").waitForExistence(timeout: 20), "and shows its page")
        shot(app, "browser-page")
        let next = app.links["Next tide"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        next.click()
        XCTAssertTrue(holding(app, "Tideflow second page.").waitForExistence(timeout: 20), "its links work")
        try XCTUnwrap(onPage(app, "Back"), "the browser has its own Back").click()
        XCTAssertTrue(holding(app, "Tideflow page, served here.").waitForExistence(timeout: 20), "Back goes back")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Clip to note'")).firstMatch.click()
        XCTAssertTrue(holding(app, "Clipped to today’s daily note").waitForExistence(timeout: 15), "Clip says where it went")
        XCTAssertTrue(comesTrue(within: 30) { noteText(todayPath).contains("Tideflow title") }, "and the page is on today")
    }

    func testATemplateFillsItsPlaceholders() {
        let app = launch()
        quickOpen(app, "Templateflow page")
        let note = editor(app, holding: "Before the template.")
        note.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("\r/tideplan")
        sleep(1)
        shot(app, "template-slash")
        app.typeText("\r")
        let day = todayPath.dropFirst("daily/".count).dropLast(".md".count)
        XCTAssertTrue(comesTrue { noteText("Templateflow page.md").contains("Plan of Templateflow page, made \(day).") },
                      "the template's words, with the note's title and the day: \(noteText("Templateflow page.md"))")
        XCTAssertFalse(noteText("Templateflow page.md").contains("{{"), "no placeholder is left")
        shot(app, "template-in")
    }

    /// Opens a type's page from the sidebar, and answers its More menu.
    private func openType(_ app: XCUIApplication, _ key: String) -> XCUIElement {
        let type = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'sidebar.type.' AND identifier ENDSWITH[c] %@", key)).firstMatch
        XCTAssertTrue(type.waitForExistence(timeout: 30), "the sidebar lists the type \(key)")
        revealInSidebar(app, type)
        type.click()
        let more = named(app, "More")
        XCTAssertTrue(more.waitForExistence(timeout: 20), "the type page has its More menu")
        return more
    }

    /// Answers the save panel with `folder`, under the name it proposes.
    private func save(_ app: XCUIApplication, in folder: URL) {
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 10), "it asks where to save")
        app.typeKey("g", modifierFlags: [.command, .shift])
        sleep(1)
        app.typeText(folder.path + "\r")
        sleep(2)
        save.click()
    }

    /// The exported page stands alone: Kore's look, tables, the vault's
    /// pictures inside it and a button that prints it (note-export.ts).
    func testANoteGoesOutAsAPageThatStandsAlone() throws {
        guard ProcessInfo.processInfo.environment["KORE_UITEST_SHELF"] != nil else { throw XCTSkip("no ci/seed-flows.py") }
        let shelf = flowRoot("KORE_UITEST_SHELF"), app = launch()
        quickOpen(app, "Exportflow page")
        XCTAssertTrue(editor(app, holding: "Exportflow words").exists)
        app.buttons["More"].firstMatch.click()
        let export = named(app, "Export as HTML…")
        XCTAssertTrue(export.waitForExistence(timeout: 10), "the page's menu has it")
        export.click()
        save(app, in: shelf)
        XCTAssertTrue(comesTrue { !noteText("Exportflow page.html", in: shelf).isEmpty }, "the file is there")
        let page = noteText("Exportflow page.html", in: shelf)
        for part in ["<title>Exportflow page</title>", "<b>bold</b>", "<table>", "src=\"data:image/", "window.print()"] {
            XCTAssertTrue(page.contains(part), "the page has \(part)")
        }
        XCTAssertFalse(page.contains("Exportflow secret"), "and nothing of the properties")
    }

    /// A type lists the notes of the types that build on it, and can show its own alone.
    func testATypeListsTheOnesThatBuildOnIt() {
        let app = launch()
        _ = openType(app, "vessel")
        XCTAssertTrue(comesTrue { onPage(app, "Vesselflow plain") != nil }, "its own note is there")
        XCTAssertTrue(comesTrue(within: 5) { onPage(app, "Vesselflow tug") != nil }, "and the note of a type that builds on it")
        shot(app, "type-inherited")
        pick(app, "Only #vessel", from: named(app, "Filter"))
        XCTAssertTrue(comesTrue(within: 5) { onPage(app, "Vesselflow tug") == nil }, "its own alone, when asked")
        XCTAssertNotNil(onPage(app, "Vesselflow plain"))
        shot(app, "type-own-only")
    }

    /// The key a property is kept under, changed in Edit type: Save offers to
    /// move the values, and the notes follow.
    func testAPropertysKeyIsChangedAndTheNotesFollow() {
        let app = launch()
        pick(app, "Edit the type", from: openType(app, "buoy"))
        let key = app.buttons["Edit frontmatter key"].firstMatch
        XCTAssertTrue(key.waitForExistence(timeout: 10), "each property says its key")
        reveal(app, key)
        key.click()
        let field = app.textFields["Frontmatter key"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "a click opens it")
        field.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("hue")
        XCTAssertTrue(holding(app, "Notes keep their values under colour").waitForExistence(timeout: 5), "it says what Save will ask")
        shot(app, "type-key")
        element(app, "type-save").click()
        let move = app.windows.buttons["Save and move values"].firstMatch
        XCTAssertTrue(move.waitForExistence(timeout: 10), "Save asks about the values")
        move.click()
        XCTAssertTrue(comesTrue { noteText("tags/buoy.md").contains("key: hue") && noteText("Buoyflow red.md").contains("hue: red") },
                      "\(noteText("tags/buoy.md")) \(noteText("Buoyflow red.md"))")
        XCTAssertFalse(noteText("Buoyflow red.md").contains("colour:"), "no value is left behind")
    }

    func testATypeGoesOutAsCSVAndComesBackAsNotes() throws {
        guard ProcessInfo.processInfo.environment["KORE_UITEST_SHELF"] != nil else { throw XCTSkip("no ci/seed-flows.py") }
        let shelf = flowRoot("KORE_UITEST_SHELF"), app = launch()
        let more = openType(app, "ferry")

        pick(app, "Export CSV", from: more)
        save(app, in: shelf)
        XCTAssertTrue(comesTrue { !noteText("ferry.csv", in: shelf).isEmpty }, "the file is there")
        let lines = noteText("ferry.csv", in: shelf).components(separatedBy: "\r\n")
        XCTAssertEqual(lines.first, "Title,Harbour,Seats,Path")
        XCTAssertTrue(lines.contains { $0.hasPrefix("Morning ferry,\"North, by the crane\",120,") }, "a comma in a cell stays in its cell: \(lines)")

        pick(app, "Import CSV", from: more)
        choose(app, shelf.appending(path: "night-ferries.csv").path, button: "Open")
        XCTAssertTrue(holding(app, "Imported 2 notes").waitForExistence(timeout: 15), "each row is a note")
        let made = waitForFile("Kestrel quay") { !$0.isEmpty }
        XCTAssertTrue(made.contains("seats: 40") && made.contains("ferry"), "with its fields and its type: \(made)")
        XCTAssertTrue(comesTrue(within: 10) { onPage(app, "Night ferry") != nil }, "and the table shows it")
        shot(app, "type-imported")
    }

    func testTasksByViewLayoutAndFilter() throws {
        let app = launch()
        menu(app, "Tasks")
        func task(_ word: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", word, word)).firstMatch
        }
        /// A view's chip: the ones on the line of Done, which no other row is named.
        func chip(_ title: String) throws -> XCUIElement {
            let line = app.buttons["Done"].firstMatch
            XCTAssertTrue(line.waitForExistence(timeout: 15), "the views are chips")
            let same = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).allElementsBoundByIndex
            return try XCTUnwrap(same.first { abs($0.frame.midY - line.frame.midY) < 3 }, "\(title) is one of them")
        }
        try chip("All").click()
        app.buttons["Search tasks"].firstMatch.click()
        let search = field(app, "Search or #tag…")
        XCTAssertTrue(search.waitForExistence(timeout: 10), "the search field opens")
        search.click()
        search.typeText("#dockflow")
        let hull = task("dockflowhull"), mast = task("dockflowmast"), rope = task("dockflowrope")
        XCTAssertTrue(hull.waitForExistence(timeout: 20) && mast.exists, "a tag finds its tasks")
        XCTAssertFalse(task("keyflowplant").exists, "and only those")
        XCTAssertFalse(rope.exists, "a ticked one stays out")

        app.buttons["Board"].firstMatch.click()
        XCTAssertTrue(comesTrue { hull.exists && mast.exists && abs(hull.frame.minY - mast.frame.minY) < 6 && hull.frame.minX + 200 < mast.frame.minX },
                      "on the board today's and tomorrow's stand side by side")
        XCTAssertLessThan(hull.frame.height, 40, "a card's words take its width, the day and the note go under them")
        shot(app, "tasks-board")
        app.buttons["List"].firstMatch.click()
        XCTAssertTrue(comesTrue { hull.exists && mast.exists && hull.frame.maxY < mast.frame.minY }, "in the list one under the other")

        pick(app, "Show archived tasks", from: element(app, "tasks.filters"))
        XCTAssertTrue(rope.waitForExistence(timeout: 15), "the filters bring the ticked one back")
        pick(app, "Show archived tasks", from: element(app, "tasks.filters"))
        XCTAssertTrue(rope.waitForNonExistence(timeout: 10), "and leave it out again")

        try chip("Today").click()
        XCTAssertTrue(mast.waitForNonExistence(timeout: 10) && hull.exists, "Today has what is due today")
        try chip("Upcoming").click()
        XCTAssertTrue(hull.waitForNonExistence(timeout: 10) && mast.exists, "Upcoming what comes after")
        shot(app, "tasks-upcoming")
        try chip("All").click()
    }

    /// The Priority and Due filters, each a menu inside the filters' own.
    func testTasksByPriorityAndDate() {
        let app = launch()
        menu(app, "Tasks")
        let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All'")).allElementsBoundByIndex
        let line = app.buttons["Done"].firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 15), "the views are chips")
        all.first { abs($0.frame.midY - line.frame.midY) < 3 }?.click()
        app.buttons["Search tasks"].firstMatch.click()
        let search = field(app, "Search or #tag…")
        XCTAssertTrue(search.waitForExistence(timeout: 10), "the search field opens")
        search.click()
        search.typeText("#sailflow")
        let jib = holding(app, "sailflowjib"), boom = holding(app, "sailflowboom"), keel = holding(app, "sailflowkeel")
        XCTAssertTrue(jib.waitForExistence(timeout: 20) && boom.exists && keel.exists, "every task of the tag shows")

        func filter(_ menu: String, _ choice: String) {
            element(app, "tasks.filters").click()
            sleep(1)
            app.typeText(menu)
            app.typeKey(.rightArrow, modifierFlags: [])
            sleep(1)
            shot(app, "tasks-filter-\(menu)")
            app.typeText(choice)
            app.typeKey(.return, modifierFlags: [])
            sleep(1)
        }
        filter("priority", "high")
        XCTAssertTrue(boom.waitForNonExistence(timeout: 10) && keel.waitForNonExistence(timeout: 5) && jib.exists, "High keeps the one marked !!")
        filter("priority", "medium")
        XCTAssertTrue(boom.waitForExistence(timeout: 10) && jib.exists, "Medium or higher takes the one marked ! too")
        XCTAssertFalse(keel.exists, "and still not the one with no priority")
        pick(app, "Clear filters", from: element(app, "tasks.filters"))
        XCTAssertTrue(keel.waitForExistence(timeout: 10), "Clear filters brings them all back")
        filter("due", "no")
        XCTAssertTrue(jib.waitForNonExistence(timeout: 10) && boom.exists && keel.exists, "No date leaves the dated one out")
        pick(app, "Clear filters", from: element(app, "tasks.filters"))
        XCTAssertTrue(jib.waitForExistence(timeout: 10), "and back")
    }

    func testTrackpadFeedbackTurnsOffAndStaysOff() {
        var app = launch()
        func knob() -> XCUIElement {
            openSettings(app, page: "Appearance")
            let box = app.checkBoxes["Trackpad feedback"].firstMatch
            let knob = box.waitForExistence(timeout: 5) ? box : app.switches["Trackpad feedback"].firstMatch
            XCTAssertTrue(knob.waitForExistence(timeout: 5), "Appearance has Trackpad feedback")
            reveal(app, knob)
            return knob
        }
        func isOn(_ knob: XCUIElement) -> Bool { "\(knob.value ?? "")" == "1" }
        let first = knob()
        XCTAssertTrue(isOn(first), "it is on to start with")
        first.click()
        XCTAssertTrue(comesTrue(within: 5) { !isOn(first) }, "a click turns it off")
        shot(app, "trackpad-feedback-off")
        app.terminate()
        app = launch()
        let second = knob()
        XCTAssertFalse(isOn(second), "it is still off after a relaunch")
        second.click()
        XCTAssertTrue(comesTrue(within: 5) { isOn(second) }, "and comes back on")
    }

    func testDatesAreWrittenAsPicked() {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        func today(_ pattern: String) -> String { format.dateFormat = pattern; return format.string(from: Date()) }
        let day = Calendar.current.component(.day, from: Date())
        let ending = (11...13).contains(day) ? "th" : [1: "st", 2: "nd", 3: "rd"][day % 10] ?? "th"
        let words = "\(today("MMMM")) \(day)\(ending), \(today("yyyy"))", iso = today("yyyy-MM-dd"), title = "\(today("EEE")), \(iso)"
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the day opens")
        XCTAssertFalse(named(app, title).exists, "a day is written in words to start with")

        openSettings(app, page: "Writing")
        let date = named(app, words)
        XCTAssertTrue(date.waitForExistence(timeout: 10), "Date shows today as it is written")
        reveal(app, date)
        pick(app, iso, from: date)
        XCTAssertTrue(named(app, iso).waitForExistence(timeout: 5), "another way is picked")
        pick(app, "24-hour", from: named(app, "12-hour"))
        XCTAssertTrue(named(app, "24-hour").waitForExistence(timeout: 5), "so is the clock")
        shot(app, "dates-picked")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(named(app, title).waitForExistence(timeout: 10), "today's title follows at once")
        shot(app, "dates-daily")

        // Back as the other flows need them.
        openSettings(app, page: "Writing")
        let picked = named(app, iso)
        XCTAssertTrue(picked.waitForExistence(timeout: 10))
        reveal(app, picked)
        pick(app, words, from: picked)
        pick(app, "12-hour", from: named(app, "24-hour"))
        XCTAssertTrue(named(app, words).waitForExistence(timeout: 5), "and back to words")
    }
}
