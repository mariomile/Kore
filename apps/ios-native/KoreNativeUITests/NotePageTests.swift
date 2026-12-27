import XCTest

/// Note page, periodic notes and templates (bench/screenshots/v21-notepage-*).
/// Each test checks the files on disk. Vault: bench/make-page-vault.py.
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/NotePageTests
final class NotePageTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var today: String { Date.now.localDay }

    override func setUp() {
        continueAfterFailure = true
        let fm = FileManager.default
        try? fm.createDirectory(atPath: vault + "/templates", withIntermediateDirectories: true)
        try? "## Plan\n\n- [ ] Review {{title}}\n".write(toFile: vault + "/templates/daily.md", atomically: true, encoding: .utf8)
        try? "## Goals for {{title}}\n\nStarts {{date:iso}}\n".write(toFile: vault + "/templates/weekly.md", atomically: true, encoding: .utf8)
        try? "---\ntitle: Meeting\ntags:\n  - meeting\n---\n## Agenda for {{date:iso}}\n".write(toFile: vault + "/templates/meeting.md", atomically: true, encoding: .utf8)
        try? fm.removeItem(atPath: vault + "/daily/\(today).md")
        try? fm.removeItem(atPath: vault + "/weekly")
        try? "---\nstatus: Draft\n---\n# Props Note\n\nBody text.\n".write(toFile: vault + "/Props Note.md", atomically: true, encoding: .utf8)
        try? "---\nicon: 🚀\ncover: attachments/atlas-board.png\ntags:\n  - alpha\n---\n# Dressed Note\n\nBody text.\n".write(toFile: vault + "/Dressed Note.md", atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        p(1.5)
    }

    private func p(_ s: Double) { Thread.sleep(forTimeInterval: s) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/v21-notepage-\(tag)-\(scheme).png"))
    }

    private func open(_ path: String) {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? path
        app.open(URL(string: "korenative://open?path=\(encoded)")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        p(1.8)
    }

    /// The editor on screen: the day pager keeps neighbouring pages' editors at zero width.
    private func editor() -> XCUIElement {
        let views = app.textViews.allElementsBoundByIndex
        return views.first { $0.frame.width > 0 } ?? app.textViews.firstMatch
    }

    private func read(_ path: String) -> String {
        (try? String(contentsOfFile: vault + "/" + path, encoding: .utf8)) ?? ""
    }

    private func wait(_ path: String, _ ok: (String) -> Bool) -> Bool {
        for _ in 0..<25 where !ok(read(path)) { p(0.3) }
        return ok(read(path))
    }

    private func menu(_ item: String) {
        app.buttons["Note actions"].firstMatch.tap()
        p(0.6)
        // The note's shape (type, tags, properties, icon, cover) is one level down.
        if !app.buttons[item].firstMatch.exists, app.buttons["Type, tags and look"].firstMatch.exists {
            app.buttons["Type, tags and look"].firstMatch.tap()
            p(0.6)
        }
        app.buttons[item].firstMatch.tap()
        p(0.8)
    }

    func testDailySeedIsShownButNotWrittenUntilEdited() {
        XCTAssertTrue(app.staticTexts["Plan"].firstMatch.waitForExistence(timeout: 4) || app.textViews.firstMatch.value as? String != nil)
        shot("daily-seed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault + "/daily/\(today).md"), "showing the template writes nothing")
        let editor = editor()
        // The day pager keeps its neighbours' editors in the tree: tap the
        // visible page by its point, as a finger would.
        editor.tapMiddle()
        p(1)
        app.typeText("Typed")
        XCTAssertTrue(wait("daily/\(today).md") { $0.contains("## Plan") && $0.contains("- [ ] Review ") && $0.contains("Typed") }, read("daily/\(today).md"))
    }

    func testWeeklyNoteFromWeekPill() {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Open week'")).firstMatch.tap()
        p(1.8)
        shot("weekly")
        XCTAssertTrue(app.buttons["This week"].exists || app.buttons["Previous week"].exists, "the weekly header shows")
        // The page's editor scrolls under the header: tap the end of the seed's last line.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 380, dy: 328)).tap()
        p(0.8)
        app.typeText("Typed")
        XCTAssertTrue(wait("weekly") { _ in (try? FileManager.default.contentsOfDirectory(atPath: self.vault + "/weekly"))?.first != nil })
        let file = (try? FileManager.default.contentsOfDirectory(atPath: vault + "/weekly"))?.first ?? ""
        XCTAssertTrue(read("weekly/" + file).contains("## Goals for Week"), read("weekly/" + file))
    }

    func testMonthPicker() {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pick a day'")).firstMatch.tap()
        p(1)
        shot("month-picker")
        app.buttons["Next year"].tap()
        p(0.4)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'March'")).firstMatch.tap()
        p(1)
        let year = Calendar.current.component(.year, from: .now) + 1
        XCTAssertTrue(app.buttons["Pick a day, March \(year)"].waitForExistence(timeout: 3), "the strip moved to March next year")
    }

    func testSlashTemplate() {
        open("Props Note.md")
        let editor = editor()
        editor.tapMiddle()
        editor.typeText("\n/meet")
        p(1)
        shot("slash-template")
        app.buttons["Meeting"].firstMatch.tap()
        XCTAssertTrue(wait("Props Note.md") { $0.contains("## Agenda for \(self.today)") && $0.contains("- meeting") && $0.contains("status: Draft") && !$0.contains("title: Meeting") }, read("Props Note.md"))
    }

    func testPrivateAndProperties() {
        open("Props Note.md")
        shot("props")
        // A text property: its value opens for editing, and closing writes it.
        let status = app.buttons.matching(NSPredicate(format: "label ENDSWITH ', Draft'")).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 5), "the note's property is on the page")
        status.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the value opens for editing")
        app.typeText(" two")
        // Back to the list of properties, which has the Close.
        app.navigationBars["status"].buttons.firstMatch.tap()
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5), "the list of properties is back")
        close.tap()
        XCTAssertTrue(wait("Props Note.md") { $0.contains("status: Draft two") }, read("Props Note.md"))
        menu("Lock from AI")
        XCTAssertTrue(wait("Props Note.md") { $0.contains("private: true") }, read("Props Note.md"))
        menu("Unlock")
        XCTAssertTrue(wait("Props Note.md") { !$0.contains("private") }, read("Props Note.md"))
        // No type and no tag: no "+" under the title, Add tag is in ⋯ (as on Tauri's phone).
        XCTAssertFalse(app.buttons["Add a type or a tag"].exists)
        menu("Add tag")
        p(1)
        shot("add-tag")
        app.typeText("harbor")
        let create = app.buttons["Create #harbor"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 5), "a tag nobody has yet can be made")
        create.tap()
        XCTAssertTrue(wait("Props Note.md") { $0.contains("- harbor") }, read("Props Note.md"))
    }

    func testIconCoverAndTags() {
        open("Dressed Note.md")
        shot("icon-cover")
        menu("Remove icon")
        XCTAssertTrue(wait("Dressed Note.md") { !$0.contains("icon:") }, read("Dressed Note.md"))
        menu("Change cover")
        shot("cover-sheet")
        app.buttons["Close"].firstMatch.tap()
        p(0.8)
        // Long press a tag chip, remove it.
        app.buttons["Tag alpha"].firstMatch.press(forDuration: 1.0)
        p(0.6)
        shot("tag-menu")
        app.buttons["Remove tag"].firstMatch.tap()
        XCTAssertTrue(wait("Dressed Note.md") { !$0.contains("alpha") }, read("Dressed Note.md"))
    }
}
