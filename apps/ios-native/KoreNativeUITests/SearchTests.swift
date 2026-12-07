import XCTest

/// Search operators, chips, tag suggestions, folder actions and Tasks against a
/// vault from `bench/make-search-vault.py` (screenshots v21-search-*):
///
///     python3 bench/make-search-vault.py $KORE_VAULT
///
/// Results are read off the screen; folder actions and task edits are checked
/// on the files on disk.
final class SearchTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }

    override func setUp() {
        continueAfterFailure = true
    }

    private func launch(vault path: String? = nil) {
        app.launchArguments = ["-KoreVaultPath", path ?? vault, "-list.openOnFolders", "NO", "-editor.textSize", "17"]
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

    private func openAll() {
        app.buttons["All notes"].firstMatch.tap()
        p(0.8)
    }

    /// A row's title on screen (rows and chips both are buttons or texts).
    private func shown(_ title: String) -> Bool {
        app.staticTexts[title].firstMatch.exists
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
        for title in shows { XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 4), "“\(query)” shows \(title)") }
        for title in hides { XCTAssertFalse(shown(title), "“\(query)” hides \(title)") }
    }

    // MARK: Search operators

    func testOperators() {
        launch()
        openAll()
        expect("#work ", shows: ["Deep work", "Draft ideas", "Roadmap", "Old idea"], hides: ["Pinned thing", "Garden"])
        shot("work-tag")
        expect("#work -#draft", shows: ["Deep work", "Roadmap", "Old idea"], hides: ["Draft ideas"])
        let tenDaysAgo = Calendar.current.date(byAdding: .day, value: -10, to: .now)!.formatted(.iso8601.year().month().day())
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
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Call Ada'")).firstMatch.waitForExistence(timeout: 3) || app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Coffee with'")).firstMatch.exists, "links:Kore finds the daily note that links it")
        expect("is:daily", shows: [], hides: ["Deep work"])
        expect("zzzzqq", shows: ["No results"], hides: ["Deep work"])
        shot("no-results")
    }

    // MARK: A `#` switches the chips to tag suggestions

    func testTagSuggestionsAndChips() {
        launch()
        openAll()
        type("#wo")
        let work = app.buttons.containing(NSPredicate(format: "label BEGINSWITH '#work'")).firstMatch
        XCTAssertTrue(work.waitForExistence(timeout: 4), "typing # offers the matching tags")
        XCTAssertFalse(app.buttons["Pinned"].firstMatch.exists, "the suggestions replace the chip row")
        shot("tag-suggestions")
        work.tap()
        p(0.8)
        XCTAssertEqual(field.value as? String, "Search anything…", "the pick leaves the field empty (placeholder)")
        XCTAssertTrue(app.buttons["#work"].firstMatch.exists, "the Tags chip names the tag")
        XCTAssertTrue(shown("Deep work") && shown("Draft ideas") && shown("Old idea"), "nested tags count")
        XCTAssertFalse(shown("Pinned thing"))

        // A second tag narrows to notes carrying both (nested match).
        type("#work/de")
        let deep = app.buttons.containing(NSPredicate(format: "label BEGINSWITH '#work/deep'")).firstMatch
        XCTAssertTrue(deep.waitForExistence(timeout: 4))
        deep.tap()
        p(0.8)
        XCTAssertTrue(app.buttons["#work +1"].firstMatch.exists, "two tags on one chip")
        XCTAssertTrue(shown("Deep work") && shown("Roadmap"))
        XCTAssertFalse(shown("Draft ideas"), "needs both tags")
        shot("multi-tag")

        // A chip and typed words are one query.
        type("quarter")
        XCTAssertTrue(app.staticTexts["Roadmap"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(shown("Deep work"), "the words narrow the chip's notes")
        XCTAssertFalse(shown("Draft ideas"), "the chip narrows the words' notes")
        shot("chip-and-words")

        // The filters stay when a note is opened and closed, and across tabs.
        app.staticTexts["Roadmap"].firstMatch.tap()
        p(1.5)
        app.navigationBars.buttons.firstMatch.tap()
        p(1)
        XCTAssertTrue(app.buttons["#work +1"].firstMatch.exists, "the tag filter survives opening a note")
        app.buttons["Tasks"].firstMatch.tap()
        p(1)
        app.buttons["All notes"].firstMatch.tap()
        p(1)
        XCTAssertTrue(app.buttons["#work +1"].firstMatch.exists, "the tag filter survives a tab switch")
    }

    // MARK: Updated: a custom range

    func testUpdatedRange() {
        launch()
        openAll()
        app.buttons["Updated"].firstMatch.tap()
        p(1)
        XCTAssertTrue(app.staticTexts["Custom range"].firstMatch.exists || app.staticTexts["CUSTOM RANGE"].firstMatch.exists, "the sheet has a custom range")
        shot("updated-sheet")
        // From: Any sets a day, then apply.
        app.buttons["Any"].firstMatch.tap()
        p(0.5)
        app.buttons["Apply range"].firstMatch.tap()
        p(1)
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Since'")).firstMatch.exists, "the chip names the range")
        XCTAssertFalse(shown("Old idea"), "a note edited 40 days ago is out of a range that starts today")
        XCTAssertTrue(shown("Deep work"))
        shot("updated-range")
    }

    // MARK: Folder page: sort, include subfolders, rename, move, trash

    func testFolderActions() {
        launch()
        openAll()
        app.buttons["Folders"].firstMatch.tap()
        p(1)
        app.buttons.containing(NSPredicate(format: "label CONTAINS 'Projects'")).firstMatch.tap()
        p(1)
        XCTAssertTrue(shown("Garden"))
        XCTAssertTrue(shown("Roadmap"), "a folder page lists its subfolders' notes by default")
        shot("folder-projects")

        // The sort applies to folder pages: Title, Z to A.
        app.buttons["Sort"].firstMatch.tap()
        p(0.8)
        app.buttons["Title"].firstMatch.tap()
        p(0.4)
        app.segmentedControls.buttons.element(boundBy: 1).tap()
        p(0.4)
        app.buttons["Close"].firstMatch.tap()
        p(0.8)
        let titles = ["Roadmap", "Project Atlas", "Kore", "Garden", "Atlas Launch Plan"]
        let ys = titles.map { app.staticTexts[$0].firstMatch.frame.minY }
        XCTAssertEqual(ys, ys.sorted(), "Z to A on the folder page: \(titles.enumerated().map { "\($1)=\(ys[$0])" })")
        shot("folder-sorted")
        app.buttons["Sort"].firstMatch.tap()
        p(0.8)
        app.buttons["Last updated"].firstMatch.tap()
        p(0.3)
        app.buttons["Close"].firstMatch.tap()
        p(0.5)

        // Include subfolders off: Kore's notes leave the page.
        app.buttons["Folder actions"].firstMatch.tap()
        p(1)
        shot("folder-actions")
        app.switches.firstMatch.tap()
        p(0.5)
        app.swipeDown(velocity: .fast)
        p(1)
        XCTAssertFalse(shown("Roadmap"), "with subfolders off, only the folder's own notes")
        XCTAssertTrue(shown("Garden"))
        app.buttons["Folder actions"].firstMatch.tap()
        p(1)
        app.switches.firstMatch.tap()
        p(0.5)
        app.swipeDown(velocity: .fast)
        p(1)
        XCTAssertTrue(shown("Roadmap"), "back on")

        // Into the Kore subfolder: rename, move, trash.
        app.buttons.containing(NSPredicate(format: "label CONTAINS 'Kore'")).firstMatch.tap()
        p(1)
        app.buttons["Folder actions"].firstMatch.tap()
        p(1)
        app.buttons["Rename"].firstMatch.tap()
        p(1)
        let name = app.alerts.textFields.firstMatch
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4))
        name.typeText("Kore Two")
        app.alerts.buttons["Rename"].firstMatch.tap()
        waitFor("the folder was renamed on disk") { exists("Projects/Kore Two/Roadmap.md") && !exists("Projects/Kore") }
        shot("folder-renamed")

        app.buttons["Folder actions"].firstMatch.tap()
        p(1)
        app.buttons["Move to…"].firstMatch.tap()
        p(1.2)
        shot("folder-move")
        app.buttons.containing(NSPredicate(format: "label CONTAINS 'Knowledge'")).firstMatch.tap()
        p(0.8)
        let confirm = app.buttons["Move here"].firstMatch
        if confirm.waitForExistence(timeout: 2) { confirm.tap() }
        waitFor("the folder moved under Knowledge") { exists("Knowledge/Kore Two/Roadmap.md") && !exists("Projects/Kore Two") }

        app.buttons["Folder actions"].firstMatch.tap()
        p(1)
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
        XCTAssertTrue(app.staticTexts["Kore"].firstMatch.exists, "the folder note is the project")
        XCTAssertTrue(app.staticTexts["Draft the Kore brief"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Review the roadmap with Ada"].firstMatch.exists, "a note under the project folder joins it")
        XCTAssertTrue(app.staticTexts["Call Ada about Kore"].firstMatch.exists, "a daily task that links the project joins it")
        XCTAssertTrue(app.staticTexts["Garden"].firstMatch.exists, "a regular note is its own project")
        shot("tasks-projects")

        // The row shows the due time; the sheet holds Complete, Convert, Delete.
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '09:30'")).firstMatch.exists, "the due time shows on the row")
        app.staticTexts["Draft the Kore brief"].firstMatch.tap()
        p(1.2)
        XCTAssertTrue(app.buttons["Complete"].firstMatch.exists && app.buttons["Convert to bullet"].firstMatch.exists && app.buttons["Delete"].firstMatch.exists)
        shot("tasks-sheet")
        app.buttons["Convert to bullet"].firstMatch.tap()
        waitFor("the task became a bullet") { read("Projects/Kore/Kore.md").contains("- Draft the Kore brief") && !read("Projects/Kore/Kore.md").contains("[ ] Draft the Kore brief") }
        p(0.8)
        app.staticTexts["Review the roadmap with Ada"].firstMatch.tap()
        p(1.2)
        app.buttons["Delete"].firstMatch.tap()
        waitFor("the task line is gone") { !read("Projects/Kore/Roadmap.md").contains("Review the roadmap") }
        p(0.8)

        // "+" on a group header adds to that note.
        app.buttons["Add a task to Kore"].firstMatch.tap()
        p(1)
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
        let today = Date().formatted(.iso8601.year().month().day())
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
        XCTAssertTrue(app.staticTexts["Couldn't load your notes"].firstMatch.waitForExistence(timeout: 6), "an unreadable vault says so")
        shot("load-failed")
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked)
        app.buttons["Try again"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["A note"].firstMatch.waitForExistence(timeout: 6), "Try again loads the notes")
    }
}
