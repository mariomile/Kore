import XCTest

/// Search operators, filters, tag suggestions, folder actions and Tasks against a
/// vault from `bench/make-search-vault.py` (screenshots v21-search-*):
///
///     python3 bench/make-search-vault.py $KORE_VAULT
///
/// Results are read off the screen; folder actions and task edits are checked
/// on the files on disk.
final class SearchTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    /// The vault under test: KORE_VAULT, or a copy of it for a test that moves files.
    private var copy: String?
    private var vault: String { copy ?? env["KORE_VAULT"] ?? "/nonexistent" }

    /// Points the test at its own copy of the vault, so the files it moves stay out of the other tests' way.
    private func useCopy(_ suffix: String) {
        let source = env["KORE_VAULT"] ?? "/nonexistent", target = source + "-" + suffix
        try? FileManager.default.removeItem(atPath: target)
        try? FileManager.default.copyItem(atPath: source, toPath: target)
        // Search starts from the notes changed last. All were written at once and the tests before
        // may have edited some, so the one looked for there could stand under the keyboard.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: target + "/Pinned thing.md")
        copy = target
    }

    override func setUp() {
        continueAfterFailure = true
    }

    private func launch(_ extra: [String] = [], vault path: String? = nil) {
        app.launchArguments = ["-KoreVaultPath", path ?? vault, "-list.openOnFolders", "NO", "-editor.textSize", "17"] + extra
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 15)
        p(1.2)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/v21-search-\(tag)-\(scheme).png"))
    }

    private func read(_ path: String) -> String {
        (try? String(contentsOfFile: vault + "/" + path, encoding: .utf8)) ?? ""
    }

    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: vault + "/" + path) }

    private func waitFor(_ what: String, _ condition: () -> Bool) {
        for _ in 0..<25 where !condition() { p(0.3) }
        XCTAssertTrue(condition(), what)
    }

    private var field: XCUIElement { app.textFields["Search anything…"] }

    /// Notes tab, then its "All notes" row.
    private func openAll() {
        app.buttons["Notes"].firstMatch.tap()
        p(0.8)
        let all = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch
        if all.waitForExistence(timeout: 3) { all.tap() }
        p(0.8)
    }

    /// The View button says how many filters are on.
    private func filterOn(_ count: Int) -> Bool {
        app.buttons["View and filters"].firstMatch.value as? String == "\(count) on"
    }

    /// A note's row on screen: its title as a text, or a row button whose label starts with it.
    private func row(_ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", title, title + ",")).firstMatch
    }

    private func shown(_ title: String) -> Bool { row(title).exists }

    /// `shown`, on the page in front: the other tabs stay in the app behind
    /// it, and the Notes and Tasks tabs answer to the same names.
    private func inSight(_ title: String) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", title, title + ","))
            .allElementsBoundByIndex.contains { $0.isHittable }
    }

    /// Drags an open sheet up to its large size.
    private func dragUp() {
        let at = { (y: Double) in self.app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: y)) }
        at(600).press(forDuration: 0.05, thenDragTo: at(150))
    }

    /// The folder page's ••• menu, then Folder actions.
    private func folderActions() {
        app.buttons["More"].firstMatch.tap()
        p(0.8)
        app.buttons["Folder actions…"].firstMatch.tap()
        p(1)
    }

    private func type(_ query: String) {
        if !field.exists { openAll() }
        let clear = app.buttons["Clear search"].firstMatch
        if clear.exists { clear.tap(); p(0.4) }
        field.tap()
        field.typeText(query)
        p(1.0)
    }

    private func expect(_ query: String, shows: [String], hides: [String]) {
        type(query)
        for title in shows { XCTAssertTrue(row(title).waitForExistence(timeout: 4), "“\(query)” shows \(title)") }
        for title in hides {
            for _ in 0..<10 where shown(title) { p(0.3) }
            XCTAssertFalse(shown(title), "“\(query)” hides \(title)")
        }
    }

    // MARK: The first letter

    /// The list keeps its notes from the first letter to its results: both
    /// search lists went empty in between. Answers are held back, so the
    /// moment lasts long enough to look at.
    func testTheFirstLetterKeepsTheListUntilItsResults() {
        // Search starts from the notes opened last: a vault where none was.
        useCopy("first-letter")
        launch(["-KoreSearchHold", "6"])
        pullSearchOpen()
        typeFirstLetter(in: "global search")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForNonExistence(timeout: 5), "Cancel closes search")
        openAll()
        field.tap()
        typeFirstLetter(in: "All notes")
    }

    /// Results come in at their best match, also over a list scrolled down.
    func testResultsStartAtTheBestMatchAfterAScroll() {
        useCopy("best-match")
        launch()
        pullSearchOpen()
        p(0.8)
        app.typeText("f")
        waitFor("“f” finds its best match") { inSight("Ideas for the weekend") && !inSight("Pinned thing") }
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        waitFor("the recent notes are back") { inSight("Pinned thing") }
        app.typeText("a")
        waitFor("“a” finds its notes") { !inSight("Pinned thing") || inSight("Draft ideas") }
        app.swipeUp()
        app.swipeUp()
        app.textFields.matching(identifier: "Search anything…").allElementsBoundByIndex.first { $0.isHittable }?.tap()
        p(0.8)
        app.typeText(XCUIKeyboardKey.delete.rawValue + "f")
        waitFor("the best match leads after a scroll too") { inSight("Ideas for the weekend") }
        shot("results-after-scroll")
    }

    private func pullSearchOpen() {
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 330, dy: 420))
        start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 200)), withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 5), "the pull opens search")
    }

    /// Types "q", which "Draft ideas" says and "Pinned thing", on top of both lists, doesn't.
    private func typeFirstLetter(in list: String) {
        let tag = list.lowercased().replacingOccurrences(of: " ", with: "-")
        waitFor("\(list) lists the notes") { inSight("Pinned thing") }
        p(0.8)
        app.typeText("q")
        XCTAssertTrue(inSight("Pinned thing"), "\(list) keeps its notes while the first letter is looked up")
        shot("first-letter-\(tag)")
        // Only a result opens its line at the letter. A row asked about while it leaves fails the flow.
        XCTAssertTrue(row("…the next quarter.").waitForExistence(timeout: 20), "\(list) finds the note")
        p(1)
        XCTAssertFalse(inSight("Pinned thing"), "the results take their place in \(list)")
        shot("first-letter-\(tag)-found")
    }

    // MARK: Search operators

    func testOperators() {
        launch()
        openAll()
        expect("#work ", shows: ["Deep work", "Draft ideas", "Roadmap", "Old idea"], hides: ["Pinned thing", "Garden"])
        shot("work-tag")
        expect("#work -#draft", shows: ["Deep work", "Roadmap", "Old idea"], hides: ["Draft ideas"])
        let tenDaysAgo = Calendar.current.date(byAdding: .day, value: -10, to: .now)!.localDay
        expect("#work updated:>\(tenDaysAgo)", shows: ["Deep work", "Draft ideas"], hides: ["Old idea"])
        expect("updated:<\(tenDaysAgo) #work", shows: ["Old idea"], hides: ["Deep work", "Draft ideas"])
        expect("prop:status=reading", shows: ["Deep work", "Roadmap"], hides: ["Draft ideas"])
        expect("[status:reading] -#work/deep", shows: [], hides: ["Deep work", "Roadmap"])
        expect("\"next quarter\"", shows: ["Draft ideas", "Roadmap"], hides: ["Deep work"])
        shot("phrase")
        expect("quarter -draft", shows: ["Roadmap"], hides: ["Draft ideas"])
        expect("path:Projects/Kore/ -file:Roadmap", shows: ["Kore"], hides: ["Roadmap", "Deep work"])
        expect("file:deep", shows: ["Deep work"], hides: ["Draft ideas"])
        expect("is:pinned", shows: ["Pinned thing"], hides: ["Deep work"])
        expect("links:Kore", shows: [], hides: ["Deep work", "Pinned thing"])
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Call Ada' OR label CONTAINS 'Coffee with'")).firstMatch.waitForExistence(timeout: 3), "links:Kore finds the daily note that links it")
        expect("is:daily", shows: [], hides: ["Deep work"])
    }

    // MARK: A `#` offers tag suggestions; a pick becomes a Tag filter

    func testTagSuggestionsAndFilters() {
        launch()
        openAll()
        type("#wo")
        let work = app.buttons.containing(NSPredicate(format: "label BEGINSWITH '#work'")).firstMatch
        XCTAssertTrue(work.waitForExistence(timeout: 4), "typing # offers the matching tags")
        shot("tag-suggestions")
        work.tap()
        p(0.8)
        XCTAssertEqual(field.value as? String, "Search anything…", "the pick leaves the field empty (placeholder)")
        XCTAssertTrue(filterOn(1), "the tag becomes a filter")
        XCTAssertTrue(shown("Deep work") && shown("Draft ideas") && shown("Old idea"), "nested tags count")
        XCTAssertFalse(shown("Pinned thing"))

        // A second tag narrows to notes carrying both (nested match).
        type("#work/de")
        let deep = app.buttons.containing(NSPredicate(format: "label BEGINSWITH '#work/deep'")).firstMatch
        XCTAssertTrue(deep.waitForExistence(timeout: 4))
        deep.tap()
        p(0.8)
        XCTAssertTrue(filterOn(1), "two tags are one Tag filter")
        XCTAssertTrue(shown("Deep work") && shown("Roadmap"))
        XCTAssertFalse(shown("Draft ideas"), "needs both tags")
        shot("multi-tag")

        // A tag filter and typed words are one query.
        type("quarter")
        XCTAssertTrue(row("Roadmap").waitForExistence(timeout: 4))
        XCTAssertFalse(shown("Deep work"), "the words narrow the filter's notes")
        XCTAssertFalse(shown("Draft ideas"), "the filter narrows the words' notes")
        shot("filter-and-words")

        // The filters stay when a note is opened and closed, and across tabs.
        row("Roadmap").tap()
        p(1.5)
        app.navigationBars.buttons.firstMatch.tap()
        p(1)
        XCTAssertTrue(filterOn(1), "the tag filter survives opening a note")
        if app.keyboards.firstMatch.exists { app.typeText(XCUIKeyboardKey.return.rawValue); p(0.6) }
        app.buttons["Tasks"].firstMatch.tap()
        p(1)
        app.buttons["Notes"].firstMatch.tap()
        p(1)
        XCTAssertTrue(filterOn(1), "the tag filter survives a tab switch")

        // Said over the notes, each comes off with a tap.
        app.buttons["Remove #work/deep"].firstMatch.tap()
        p(0.8)
        app.buttons["Remove #work"].firstMatch.tap()
        p(0.8)
        XCTAssertFalse(filterOn(1), "with both gone nothing filters")
    }

    // MARK: Updated: a custom range

    func testUpdatedRange() {
        launch()
        openAll()
        XCTAssertTrue(app.staticTexts["Today"].firstMatch.waitForExistence(timeout: 4), "the notes come in groups of days")
        app.buttons["View and filters"].firstMatch.tap()
        p(1.2)
        let updatedRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Updated'")).firstMatch
        if !updatedRow.isHittable { dragUp(); p(1) }
        XCTAssertTrue(updatedRow.waitForExistence(timeout: 4), "the View sheet lists Updated")
        updatedRow.tap()
        p(1.5)
        XCTAssertTrue(app.staticTexts["Custom range"].firstMatch.exists || app.staticTexts["CUSTOM RANGE"].firstMatch.exists, "the sheet has a custom range")
        shot("updated-sheet")
        // From: Any sets a day, then apply.
        app.buttons["Any"].firstMatch.tap()
        p(0.5)
        let apply = app.buttons["Apply range"].firstMatch
        if !apply.isHittable { dragUp(); p(1) }
        apply.tap()
        p(1)
        app.buttons["Done"].firstMatch.tap()
        p(1)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove Since'")).firstMatch.exists, "the range is said over the notes")
        XCTAssertTrue(filterOn(1), "the range is a filter")
        XCTAssertFalse(shown("Old idea"), "a note edited 40 days ago is out of a range that starts today")
        XCTAssertTrue(shown("Deep work"))
        shot("updated-range")
    }

    // MARK: Folder page: sort, include subfolders, rename, move, trash

    func testFolderActions() {
        useCopy("folders")
        launch()
        openAll()
        app.buttons["Folders"].firstMatch.tap()
        p(1)
        app.staticTexts["Projects"].firstMatch.tap()
        p(1)
        if !shown("Roadmap") {  // a run before this one left subfolders off: back to the default
            folderActions()
            app.switches.firstMatch.flipSwitch()
            p(0.5)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            p(1)
        }
        XCTAssertTrue(shown("Garden"))
        XCTAssertTrue(shown("Roadmap"), "a folder page lists its subfolders' notes by default")
        shot("folder-projects")

        // No sort on a folder page (Tauri's mobile/screens/folder.tsx has none).
        XCTAssertFalse(app.buttons["View and filters"].exists)

        // Show notes in subfolders off: Kore's notes leave the page.
        folderActions()
        shot("folder-actions")
        app.switches.firstMatch.flipSwitch()
        p(0.5)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        p(1)
        XCTAssertFalse(shown("Roadmap"), "with subfolders off, only the folder's own notes")
        XCTAssertTrue(shown("Garden"))
        folderActions()
        app.switches.firstMatch.flipSwitch()
        p(0.5)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        p(1)
        XCTAssertTrue(shown("Roadmap"), "back on")

        // Into the Kore subfolder: rename, move, trash.
        app.staticTexts["Kore"].firstMatch.tap()
        p(1)
        folderActions()
        app.buttons["Rename…"].firstMatch.tap()
        p(1)
        let name = app.textFields["ask-name"].firstMatch
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
        name.typeText("Kore Two")
        shot("folder-rename")
        app.buttons["Done"].firstMatch.tap()
        waitFor("the folder was renamed on disk") { exists("Projects/Kore Two/Roadmap.md") && !exists("Projects/Kore") }
        shot("folder-renamed")

        folderActions()
        app.buttons["Move to…"].firstMatch.tap()
        p(1.2)
        shot("folder-move")
        let find = app.textFields["Find a folder"].firstMatch
        if find.waitForExistence(timeout: 2) { find.tap(); find.typeText("Knowl"); p(2) }  // the sheet grows to full height
        app.buttons.containing(NSPredicate(format: "label CONTAINS 'Knowledge'")).firstMatch.tap()
        p(0.8)
        let confirm = app.buttons["Move here"].firstMatch
        if confirm.waitForExistence(timeout: 2) { confirm.tap() }
        waitFor("the folder moved under Knowledge") { exists("Knowledge/Kore Two/Roadmap.md") && !exists("Projects/Kore Two") }

        folderActions()
        app.buttons["Move to Trash"].firstMatch.tap()
        p(1)
        shot("folder-trash")
        app.buttons["Move to Trash"].firstMatch.tap()
        waitFor("the folder went to the vault's trash") { exists(".trash/Kore Two/Roadmap.md") && !exists("Knowledge/Kore Two") }
    }

    // MARK: Tasks

    func testTasks() {
        launch()
        app.buttons["Tasks"].firstMatch.tap()
        p(1.5)
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label MATCHES '.*Today.*[0-9]+.*'")).firstMatch.exists, "the view chips carry counts")
        shot("tasks-today")
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Projects'")).firstMatch.tap()
        p(1.2)
        XCTAssertTrue(row("Kore").exists, "the folder note is the project")
        XCTAssertTrue(row("Draft the Kore brief").exists)
        XCTAssertTrue(row("Review the roadmap with Ada").exists, "a note under the project folder joins it")
        XCTAssertTrue(row("Call Ada about Kore").exists, "a daily task that links the project joins it")
        shot("tasks-projects")
        XCTAssertTrue({ for _ in 0..<6 where !row("Garden").exists { app.swipeUp(); p(0.4) }; return row("Garden").exists }(), "a regular note is its own project")
        // Back to the very top: the group's "+" and first row are tapped below, and must not stay
        // under the view chips. Between the chips and the search field a "+" is hittable too.
        let add = app.buttons["Add a task to Kore"].firstMatch
        let chips = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Projects'")).firstMatch.frame
        func isBack() -> Bool { add.isHittable && add.frame.minY > chips.maxY }
        for _ in 0..<6 where !isBack() { app.swipeDown(); p(0.4) }
        XCTAssertTrue(isBack(), "the first group's header is back in sight")

        // The row shows the due time; the sheet holds Complete, Convert, Delete.
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '09:30'")).firstMatch.exists, "the due time shows on the row")
        row("Draft the Kore brief").tap()
        p(1.2)
        XCTAssertTrue(app.buttons["Complete"].firstMatch.exists && app.buttons["Convert to bullet"].firstMatch.exists && app.buttons["Delete"].firstMatch.exists)
        shot("tasks-sheet")
        app.buttons["Convert to bullet"].firstMatch.tap()
        waitFor("the task became a bullet") { read("Projects/Kore/Kore.md").contains("- Draft the Kore brief") && !read("Projects/Kore/Kore.md").contains("[ ] Draft the Kore brief") }
        p(0.8)
        row("Review the roadmap with Ada").tap()
        p(1.2)
        app.buttons["Delete"].firstMatch.tap()
        waitFor("the task line is gone") { !read("Projects/Kore/Roadmap.md").contains("Review the roadmap") }
        p(0.8)

        // "+" on a group header adds to that note.
        add.tap()
        // The sheet first: typed too early, the words can go to the page's search field.
        XCTAssertTrue(app.buttons["Save"].firstMatch.waitForExistence(timeout: 10), "the new task's sheet")
        p(0.6)
        if !app.keyboards.firstMatch.exists { app.textFields.firstMatch.tap(); p(0.4) }
        app.typeText("Write the Kore launch post")
        app.buttons["Save"].firstMatch.tap()
        waitFor("the new task is in the project note") { read("Projects/Kore/Kore.md").contains("- [ ] Write the Kore launch post") }
        shot("tasks-added")
    }

    func testEmptyTasksOffersAddATask() {
        let empty = vault + "-empty"
        try? FileManager.default.removeItem(atPath: empty)
        try? FileManager.default.createDirectory(atPath: empty, withIntermediateDirectories: true)
        try? "# Only note\n\nNothing to do.\n".write(toFile: empty + "/Only note.md", atomically: true, encoding: .utf8)
        launch(vault: empty)
        app.buttons["Tasks"].firstMatch.tap()
        p(1.5)
        XCTAssertTrue(app.buttons["Add a task"].firstMatch.waitForExistence(timeout: 5), "an empty view offers Add a task")
        shot("tasks-empty")
        app.buttons["Add a task"].firstMatch.tap()
        p(1)
        app.typeText("First task")
        app.buttons["Save"].firstMatch.tap()
        let today = Date().localDay
        waitFor("the task went into today's daily note") {
            (try? String(contentsOfFile: empty + "/daily/\(today).md", encoding: .utf8))?.contains("- [ ] First task") == true
        }
    }

    // MARK: Couldn't load

    func testCouldntLoadOffersTryAgain() {
        let locked = vault + "-locked"
        try? FileManager.default.removeItem(atPath: locked)
        try? FileManager.default.createDirectory(atPath: locked, withIntermediateDirectories: true)
        try? "# A note\n".write(toFile: locked + "/A note.md", atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        launch(vault: locked)
        openAll()
        XCTAssertTrue(app.staticTexts["Couldn’t load your notes"].firstMatch.waitForExistence(timeout: 6), "an unreadable vault says so")
        shot("load-failed")
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked)
        app.buttons["Try again"].firstMatch.tap()
        XCTAssertTrue(row("A note").waitForExistence(timeout: 6), "Try again loads the notes")
    }
}
