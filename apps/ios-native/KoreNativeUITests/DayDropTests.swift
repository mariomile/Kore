import XCTest

/// Signature interaction 3 (bench/spec/signature-2026-12-09): lift a block
/// on Daily (a task, or any line, as on Tauri), drag it onto a day of the
/// week strip, let go: it leaves today's note and lands at the end of that
/// day's note, and the glass Undo puts it back. Each test writes the two days it
/// uses, over any synthetic vault.
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/DayDropTests
final class DayDropTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func path(_ day: Date) -> String { "\(vault)/daily/\(day.localDay).md" }

    private func read(_ day: Date) -> String {
        (try? String(contentsOfFile: path(day), encoding: .utf8)) ?? ""
    }

    private let today = Date.now
    /// Another day of this week, with no note yet.
    private var target: Date!

    override func setUp() {
        continueAfterFailure = false
        let calendar = Calendar(identifier: .iso8601)
        let week = calendar.dateInterval(of: .weekOfYear, for: today)!.start
        target = (0..<7).map { calendar.date(byAdding: .day, value: $0, to: week)! }.first { !calendar.isDate($0, inSameDayAs: today) }!
        put(nil, at: path(target))
        put("## Morning\nCoffee with [[Ada Lovelace]] about [[Project Atlas]].\n\n- [ ] Send the Atlas brief to the team\n- [ ] Book the dentist\n- [x] Review the budget\n\n## Notes\nThe launch moved to Friday. #atlas\n", at: path(today))
    }

    func testDragTaskOntoADay() {
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        let cell = app.buttons[target.formatted(date: .complete, time: .omitted)].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 10))
        p(1.5)

        // "Book the dentist" on today's page; hold, carry it up, rest on the day.
        let row = CGFloat(Double(env["KORE_DENTIST_Y"] ?? "") ?? 359)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let task = origin.withOffset(CGVector(dx: 150, dy: row))
        let day = origin.withOffset(CGVector(dx: cell.frame.midX, dy: cell.frame.midY))
        task.press(forDuration: 0.7, thenDragTo: day, withVelocity: .slow, thenHoldForDuration: 0.6)

        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 3), "a glass Undo offers the move back")
        p(1)
        XCTAssertTrue(read(target).contains("- [ ] Book the dentist"), "the task landed in that day's note")
        XCTAssertFalse(read(today).contains("Book the dentist"), "the task left today's note")
        XCTAssertTrue(read(today).contains("- [ ] Send the Atlas brief to the team"), "the lines around it stayed")
        if let dir = env["KORE_SHOTS"] {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/sig3-moved-\(env["KORE_SCHEME"] ?? "light").png"))
        }

        undo.tap()
        p(1.5)
        XCTAssertTrue(read(today).contains("- [ ] Book the dentist"), "Undo put the task back")
        XCTAssertFalse(read(target).contains("Book the dentist"), "Undo took it out of that day")
    }

    /// Another day picked while a block is selected: its page has no selection.
    func testAnotherDayEndsTheSelection() {
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        let cell = app.buttons[target.formatted(date: .complete, time: .omitted)].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 10))
        p(1.5)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: 150, dy: CGFloat(Double(env["KORE_DENTIST_Y"] ?? "") ?? 359))).press(forDuration: 1.0)
        let turn = app.buttons["block-menu-Turn into"].firstMatch
        XCTAssertTrue(turn.waitForExistence(timeout: 3), "the hold brought the block's menu")
        turn.tap()
        XCTAssertTrue(app.buttons["To-do"].firstMatch.waitForExistence(timeout: 4), "and its sheet")
        origin.withOffset(CGVector(dx: 200, dy: 80)).tap()
        p(1)
        XCTAssertTrue(app.buttons["Done, 1 block selected"].firstMatch.exists, "the sheet closed, the block still selected")
        cell.tap()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 3), "the other day has the tab bar")
        XCTAssertTrue(app.buttons["Done, 1 block selected"].firstMatch.waitForNonExistence(timeout: 3), "and no Done")
    }

    /// Not only tasks: a plain line goes to a day the same way.
    func testDragAParagraphOntoADay() {
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        let cell = app.buttons[target.formatted(date: .complete, time: .omitted)].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 10))
        p(1.5)

        let row = CGFloat(Double(env["KORE_LAUNCH_Y"] ?? "") ?? 468)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let line = origin.withOffset(CGVector(dx: 120, dy: row))
        let day = origin.withOffset(CGVector(dx: cell.frame.midX, dy: cell.frame.midY))
        line.press(forDuration: 0.7, thenDragTo: day, withVelocity: .slow, thenHoldForDuration: 0.6)

        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 3), "a glass Undo offers the move back")
        p(1)
        XCTAssertEqual(read(target), "The launch moved to Friday. #atlas\n", "the line landed in that day's note")
        XCTAssertFalse(read(today).contains("The launch moved"), "the line left today's note")
        XCTAssertTrue(read(today).contains("## Notes"), "its heading stayed")

        undo.tap()
        p(1.5)
        XCTAssertTrue(read(today).contains("## Notes\nThe launch moved to Friday. #atlas"), "Undo put the line back under its heading")
        XCTAssertFalse(read(target).contains("The launch moved"), "Undo took it out of that day")
    }
}
