import XCTest

/// The type page's Board and Calendar layouts, as Tauri's: a lane's
/// "New in" and a day's "New on" make a note of the type with that lane's
/// value or that day's date and open it at once. Run on
/// bench/make-types-vault.py's vault (each test adds one note).
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/TypeLayoutsTests
final class TypeLayoutsTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        app.buttons["Notes"].firstMatch.tap()
        p(1.2)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    private func row(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, "\(label), ")).firstMatch
    }

    private func layout(_ name: String) {
        let project = row("Project")
        XCTAssertTrue(project.waitForExistence(timeout: 4), "no pinned Project type")
        project.tap()
        p(1.2)
        // The views sheet: a view of that name, or a new one with that layout.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'View: '")).firstMatch.tap()
        p(0.6)
        let saved = app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
        if saved.waitForExistence(timeout: 1.5) {
            saved.tap()
        } else {
            app.buttons["views-new"].firstMatch.tap()
            p(0.6)
            let layout = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
            XCTAssertTrue(layout.waitForExistence(timeout: 3), "no \(name) among the layouts")
            layout.tap()
            XCTAssertTrue(app.textFields["view-name"].firstMatch.waitForExistence(timeout: 4), "a new view asks for its name")
            app.typeText(name)
            app.buttons["Done"].firstMatch.tap()
        }
        p(1)
    }

    private func newNotes() -> [String] { notes { $0.contains("Untitled") } }

    private func notes(at path: (String) -> Bool = { _ in true }) -> [String] {
        let dir = vault + "/Active/Projects"
        let all = FileManager.default.enumerator(atPath: dir)?.compactMap { $0 as? String } ?? []
        return all.filter { $0.hasSuffix(".md") && path($0) }
            .map { (try? String(contentsOfFile: dir + "/" + $0, encoding: .utf8)) ?? "" }
    }

    /// The note page is open: its breadcrumb names the new note.
    private var opened: Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Untitled'")).firstMatch.waitForExistence(timeout: 1.5)
    }

    /// A lane's "New in" opens a note in that lane at once.
    func testBoardNewInLaneOpensTheNote() {
        layout("Board")
        let new = app.buttons["board-new-Planned"].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 3))
        new.tap()
        XCTAssertTrue(opened, "the new note opens at once")
        XCTAssertEqual(newNotes().filter { $0.contains("status: Planned") }.count, 1)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the new note asks for its title")
        app.typeText("Lane seeds")
        p(2)
        shot("layouts-board-new")
        XCTAssertEqual(notes().filter { $0.contains("# Lane seeds") && $0.contains("status: Planned") }.count, 1, "the words are the title")
    }

    /// A day's "New on" opens a note due that day.
    func testCalendarNewOnDayOpensTheNote() {
        layout("Calendar")
        let new = app.buttons["calendar-new"].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 3))
        new.tap()
        XCTAssertTrue(opened, "the new note opens at once")
        XCTAssertEqual(newNotes().filter { $0.contains("due: \(Date.now.localDay)\n") }.count, 1, "due the day the calendar opened on")
    }
}
