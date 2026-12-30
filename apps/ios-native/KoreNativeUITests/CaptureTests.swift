import XCTest

/// New opens Kore's quick capture: type a line, pick Daily, Task or Note,
/// send. Run on a copy of ci/make-vault.py's vault (it writes today's daily
/// and a new note).
final class CaptureTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10))
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    private func openCapture() -> XCUIElement {
        app.buttons["New"].firstMatch.tap()
        let field = app.descendants(matching: .any)["capture-field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 4), "New opens on the capture field")
        p(0.8)
        return field
    }

    private var today: String {
        (try? String(contentsOfFile: "\(env["KORE_VAULT"] ?? "")/daily/\(Date.now.localDay).md", encoding: .utf8)) ?? ""
    }

    private func dailyText() -> String {
        app.textViews.allElementsBoundByIndex.compactMap { $0.value as? String }.joined(separator: "\n")
    }

    func testTypedLineLandsOnTodaysDaily() {
        _ = openCapture()
        shot("capture-empty")
        XCTAssertTrue(app.buttons["capture-daily"].isSelected, "Daily is the default destination")
        app.typeText("Buy oat milk")
        shot("capture-typed")
        app.buttons["capture-send"].tap()
        p(1.5)
        XCTAssertFalse(app.descendants(matching: .any)["capture-field"].exists, "sending closes the sheet")
        app.buttons["Daily"].firstMatch.tap()
        p(1.5)
        XCTAssertTrue(dailyText().contains("Buy oat milk"), "the line is on today's daily")
    }

    func testTaskChipAddsATaskToToday() {
        _ = openCapture()
        app.typeText("Call the plumber")
        app.buttons["capture-task"].tap()
        XCTAssertTrue(app.buttons["capture-task"].isSelected)
        app.buttons["capture-send"].tap()
        p(1.5)
        // The new task opens to be edited, with the tab bar away: start again on Daily.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Daily"].firstMatch.tap()
        p(1.5)
        XCTAssertTrue(dailyText().contains("Call the plumber"), "the task is on today's daily")
        XCTAssertTrue(today.contains("- [ ] Call the plumber"), "as a task to do:\n\(today)")
    }

    func testNoteChipCreatesAndOpensANoteTitledByTheLine() {
        _ = openCapture()
        app.typeText("Trip ideas for spring")
        app.buttons["capture-note"].tap()
        app.buttons["capture-send"].tap()
        p(2)
        shot("capture-note-opened")
        XCTAssertTrue(app.buttons["back-history"].firstMatch.waitForExistence(timeout: 4), "the new note opens")
        XCTAssertTrue(dailyText().contains("Trip ideas for spring") || app.staticTexts["Trip ideas for spring"].firstMatch.exists, "titled by the line")
        XCTAssertFalse(today.contains("Trip ideas"), "the line is not on today's daily:\n\(today)")
        let names = FileManager.default.enumerator(atPath: env["KORE_VAULT"] ?? "/nonexistent")?.compactMap { $0 as? String } ?? []
        XCTAssertEqual(names.filter { $0.hasSuffix("Trip ideas for spring.md") }.count, 1, "one note of that name is in the vault")
    }
}
