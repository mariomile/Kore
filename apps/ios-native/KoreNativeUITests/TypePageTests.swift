import XCTest

/// Tauri #881 on the iPhone (bench/screenshots/v28-*): the type page's
/// search narrows rows by title and cells, and a folder page shows its
/// subfolders as cards with only its own notes. Run on bench/make-types-vault.py's
/// vault (the New row test adds one note).
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/TypePageTests
final class TypePageTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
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

    func testTypeSearchMatchesCells() {
        tap("Person")
        XCTAssertTrue(shows("Alan Turing"))
        tap("Search Person", 0.8)
        app.typeText("northwind")
        p(1)
        XCTAssertTrue(shows("Ada Lovelace"), "a cell matches")
        XCTAssertFalse(shows("Alan Turing"))
        shot("v28-type-search")
        tap("Search Person", 0.8)
        XCTAssertTrue(shows("Alan Turing"), "closing the search keeps every row")
    }

    /// Tauri's table: tinted option badges, a "+ New" last row that adds a
    /// note titled as typed.
    func testTableNewRow() {
        tap("Person")
        XCTAssertTrue(app.buttons["table-new"].waitForExistence(timeout: 4), "the last row adds a note")
        shot("b2-type-table")
        app.buttons["table-new"].tap()
        p(0.6)
        app.typeText("Barbara Liskov\n")
        p(1.5)
        XCTAssertTrue(shows("Barbara Liskov"), "the new row's note is in the table")
        shot("b2-type-table-new")
    }

    func testFolderShowsDirectChildren() {
        tap("All notes")
        tap("Folders")
        tap("CRM")
        XCTAssertTrue(row("People").waitForExistence(timeout: 3), "the subfolder is a card")
        XCTAssertFalse(shows("Ada Lovelace"), "a subfolder's notes wait until it is opened")
        shot("v28-folder-direct")
        tap("People")
        XCTAssertTrue(shows("Ada Lovelace"))
    }
}

/// Tauri #888 on the iPhone (bench/screenshots/v29-*): All notes has one
/// Show pill (notes, notes and files, no type, each type, files).
final class ShowPillTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        app.buttons["Notes"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.2)
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    private func shows(_ text: String) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists
    }

    /// A menu item, wherever the menu puts it in the tree.
    private func item(_ prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// The type is a filter of the View sheet, then a chip over the notes.
    func testTheTypeFilterPicksAType() {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "All notes")).firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.2)
        let view = app.buttons["View and filters"].firstMatch
        XCTAssertTrue(view.waitForExistence(timeout: 4))
        view.tap()
        Thread.sleep(forTimeInterval: 0.8)
        shot("v29-view-sheet")
        // Named with its value: a type's own button behind the sheet reads "Type Person".
        let typeRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Type' AND label ENDSWITH 'Any'")).firstMatch
        XCTAssertTrue(typeRow.waitForExistence(timeout: 3), "the View sheet has the Type filter")
        typeRow.tap()
        Thread.sleep(forTimeInterval: 0.8)
        shot("v29-show-menu")
        XCTAssertTrue(item("No type").waitForExistence(timeout: 3))
        app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@", "Person\\W+3")).firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.5)
        app.buttons["Done"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.2)
        shot("v29-show-type")
        XCTAssertTrue(app.buttons["Remove Person"].firstMatch.exists, "the filter is said over the notes")
        XCTAssertTrue(shows("Ada Lovelace"))
        XCTAssertFalse(shows("Atlas kickoff"), "only the type's notes")
    }
}
