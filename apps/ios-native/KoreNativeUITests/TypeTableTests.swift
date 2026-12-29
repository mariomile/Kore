import XCTest

/// The type page as a table, as Tauri's (bench/feedback/2026-12-09/tauri-reference,
/// screenshots v30-type-table-*): the view pill, Title and one column per
/// field, a row opening its note, and List bringing back the rows.
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/TypeTableTests
final class TypeTableTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO",
                               "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        app.buttons["Notes"].firstMatch.tap()
        p(1.2)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    private func row(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, "\(label), ")).firstMatch
    }

    private func tap(_ label: String, _ seconds: Double = 1.2) {
        let button = row(label)
        XCTAssertTrue(button.waitForExistence(timeout: 4), "no \(label)")
        button.tap()
        p(seconds)
    }

    private func shows(_ text: String) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists
    }

    private func choose(_ view: String) {
        // The views sheet: a view of that name, or a new one with that layout.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'View: '")).firstMatch.tap()
        p(0.6)
        let saved = app.buttons.matching(NSPredicate(format: "label == %@", view)).firstMatch
        if saved.waitForExistence(timeout: 1.5) {
            saved.tap()
        } else {
            app.buttons["views-new"].firstMatch.tap()
            p(0.6)
            let layout = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", view)).firstMatch
            XCTAssertTrue(layout.waitForExistence(timeout: 3), "no \(view) among the layouts")
            layout.tap()
            XCTAssertTrue(app.textFields["view-name"].firstMatch.waitForExistence(timeout: 4), "a new view asks for its name")
            app.typeText(view)
            app.buttons["Done"].firstMatch.tap()
        }
        p(1)
    }

    private func cell(_ note: String, _ key: String) -> XCUIElement {
        app.buttons.matching(identifier: "cell-\(note)-\(key)").firstMatch
    }

    private func personTable() {
        tap("Person")
        if app.buttons["View: Grid"].firstMatch.waitForExistence(timeout: 2) { choose("Table") }
        XCTAssertTrue(app.buttons["View: Table"].firstMatch.waitForExistence(timeout: 3))
    }

    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }

    /// Tauri #935: a value picked in a cell shows at once and is written.
    func testEditingACellShowsTheValueAtOnce() {
        personTable()
        let role = cell("Alan Turing", "role")
        XCTAssertTrue(role.waitForExistence(timeout: 3))
        role.tap()
        p(1)
        app.typeText("Logician")
        app.buttons["cell-done"].firstMatch.tap()
        // At once: no wait for a reindex.
        XCTAssertTrue(role.waitForExistence(timeout: 1))
        XCTAssertEqual(role.value as? String, "Logician")
        let file = (try? String(contentsOfFile: vault + "/CRM/People/Alan Turing.md", encoding: .utf8)) ?? ""
        XCTAssertTrue(file.contains("role: Logician"), file)
        shot("type-table-cell-edited")
    }

    /// A write that fails puts the old value back and says so.
    func testAFailedWriteRevertsTheCell() throws {
        let folder = vault + "/CRM/People"
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder)
        // A failed check leaves the test without running a `defer`, and the vault locked for the next one.
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder) }
        let before = try String(contentsOfFile: folder + "/Grace Hopper.md", encoding: .utf8)
        personTable()
        let role = cell("Grace Hopper", "role")
        XCTAssertTrue(role.waitForExistence(timeout: 3))
        role.tap()
        p(1)
        app.typeText(" and friend")
        app.buttons["cell-done"].firstMatch.tap()
        let pill = app.buttons["operation-pill"].firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 2), "says the save failed")
        XCTAssertTrue(pill.label.contains("Grace Hopper"), pill.label)
        XCTAssertEqual(role.value as? String, "Mentor", "the old value is back")
        XCTAssertEqual(try String(contentsOfFile: folder + "/Grace Hopper.md", encoding: .utf8), before)
        shot("type-table-cell-failed")
    }

    func testTypePageIsATable() {
        tap("Person")
        // The view is kept per type: an earlier run may have left Grid.
        if app.buttons["View: Grid"].firstMatch.waitForExistence(timeout: 2) { choose("Table") }
        XCTAssertTrue(app.buttons["View: Table"].firstMatch.waitForExistence(timeout: 3), "the view pill")
        XCTAssertTrue(app.buttons["column-title"].firstMatch.exists && app.buttons["column-company"].firstMatch.exists, "the header names the fields")
        shot("v30-type-table")
        choose("Grid")
        XCTAssertTrue(app.buttons["View: Grid"].firstMatch.waitForExistence(timeout: 3), "Grid is kept")
        XCTAssertTrue(shows("Alan Turing"))
        shot("v30-type-grid")
        choose("Table")
        XCTAssertTrue(app.buttons["View: Table"].firstMatch.waitForExistence(timeout: 3))
        tap("Back")
        tap("All notes")
        tap("Types")
        tap("Project")
        // The layout is kept per type: an earlier run may have left another.
        if !app.buttons["View: Table"].firstMatch.waitForExistence(timeout: 2) { choose("Table") }
        XCTAssertTrue(app.buttons["column-status"].firstMatch.exists)
        shot("v30-type-table-project")
        // The fields scroll sideways under Title.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.3))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.3)))
        p(0.8)
        shot("v30-type-table-scrolled")
        tap("Atlas", 1.5)
        XCTAssertFalse(app.buttons["View: Table"].firstMatch.exists, "a row opens its note")
    }

    /// Drags the finger right across `element`, as to bring back the columns before it.
    private func dragRight(on element: XCUIElement) {
        let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 120, dy: element.frame.midY))
        from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: 230, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0)
        p(1)
    }

    private func dragLeft(on element: XCUIElement) {
        let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 330, dy: element.frame.midY))
        from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: -230, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0)
        p(1)
    }

    /// Slower than a flick: a busy test machine drops the flick's first
    /// points, and the drag then starts off the edge.
    private func dragFromTheEdge() {
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 1, dy: 0))
        edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: 330, dy: 0)), withVelocity: .default, thenHoldForDuration: 0)
    }

    /// Opens the app again on a type of these tests' own, wider than any
    /// iPhone's screen, so they run on every test vault, and a note that shows it.
    private func openWithAWideType() throws {
        let files = [
            "tags/voyage.md": "---\nkore: tag\nproperties:\n"
                + ["Harbor", "Captain", "Cargo", "Weather"].map { "  - name: \($0)\n    key: \($0.lowercased())\n    type: text\n" }.joined()
                + "---\n# Voyage\n",
            "Voyages/North Sea.md": "---\ntags: [voyage]\nharbor: Bergen\n---\n# North Sea\n",
            "Voyages/Sideways.md": "# Sideways\n\n```collection\ntag: voyage\nview: table\n```\n",
        ]
        app.terminate()
        for (path, text) in files {
            let file = URL(fileURLWithPath: vault).appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        app.buttons["Notes"].firstMatch.tap()
        p(1.2)
    }

    /// A swipe right on a wide table moves its columns and never closes the
    /// page; the screen's edge still goes back.
    func testASwipeRightMovesTheTableAndKeepsThePage() throws {
        try openWithAWideType()
        tap("Voyage")
        XCTAssertTrue(app.buttons["View: Table"].firstMatch.waitForExistence(timeout: 3), "a type opens as a table")
        let harbor = cell("North Sea", "harbor")
        XCTAssertTrue(harbor.waitForExistence(timeout: 3), "the table shows its fields")
        let rest = harbor.frame.minX
        dragLeft(on: harbor)
        XCTAssertLessThan(harbor.frame.minX, rest - 40, "the fields slid left")
        dragRight(on: harbor)
        XCTAssertTrue(app.buttons["View: Table"].firstMatch.exists, "the page is still open")
        XCTAssertEqual(harbor.frame.minX, rest, accuracy: 2, "the fields came back")
        dragRight(on: harbor)
        XCTAssertTrue(app.buttons["View: Table"].firstMatch.exists, "at the first column too")
        dragFromTheEdge()
        shot("type-table-edge-swipe")
        XCTAssertTrue(app.buttons["View: Table"].firstMatch.waitForNonExistence(timeout: 3), "the edge swipe goes back")
    }

    /// The same inside a note opened from its row (the zoom transition, with
    /// swipes of its own).
    func testASwipeRightOnATableInsideANoteKeepsTheNote() throws {
        try openWithAWideType()
        tap("All notes")
        tap("Sideways", 2)
        let title = app.staticTexts.matching(NSPredicate(format: "label == 'Title'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the table is in the note")
        let rest = title.frame.minX
        dragLeft(on: title)
        XCTAssertLessThan(title.frame.minX, rest - 40, "the fields slid left")
        dragRight(on: title)
        XCTAssertTrue(title.exists, "the note is still open")
        XCTAssertEqual(title.frame.minX, rest, accuracy: 2, "the fields came back")
        for _ in 0..<3 {
            dragRight(on: title)
            XCTAssertTrue(title.exists, "at the first column too")
        }
        shot("note-table-swiped")
        dragFromTheEdge()
        XCTAssertTrue(title.waitForNonExistence(timeout: 3), "the edge swipe goes back")
        // Off the table, the page still goes back from anywhere.
        tap("Sideways", 2)
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let below = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.75))
        below.press(forDuration: 0.05, thenDragTo: below.withOffset(CGVector(dx: 230, dy: 0)), withVelocity: .default, thenHoldForDuration: 0)
        XCTAssertTrue(title.waitForNonExistence(timeout: 3), "a swipe below the table goes back")
    }
}
