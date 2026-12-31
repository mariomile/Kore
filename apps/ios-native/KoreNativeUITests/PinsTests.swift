import XCTest

/// The Pinned card on the Notes home, its Add folder or type sheet, the
/// home's search, and Pin in a folder's actions
/// (bench/screenshots/v27-*). Pins write `.kore.json`, so run it on a copy
/// of bench/make-types-vault.py's vault.
///
///     KORE_VAULT=<copy> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/PinsTests
final class PinsTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    /// The pins and the types' order, as they were: the flows after these
    /// open the same vault.
    private var choices: URL { URL(fileURLWithPath: env["KORE_VAULT"] ?? "/nonexistent").appendingPathComponent(".kore.json") }

    override func setUp() {
        continueAfterFailure = false
        let before = try? Data(contentsOf: choices)
        addTeardownBlock { @MainActor [app, choices] in
            app.terminate()
            if let before { try? before.write(to: choices, options: .atomic) } else { try? FileManager.default.removeItem(at: choices) }
        }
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

    private func tap(_ label: String, _ seconds: Double = 1.2) {
        let button = row(label)
        XCTAssertTrue(button.waitForExistence(timeout: 4), "no \(label)")
        button.tap()
        p(seconds)
    }

    /// A row's label carries its count ("Projects, 3 notes").
    private func row(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, "\(label), ")).firstMatch
    }

    func testPinnedEditAndPicker() {
        XCTAssertTrue(app.staticTexts["Pinned"].firstMatch.exists)
        XCTAssertTrue(row("All notes").exists)
        shot("v27-notes-home")
        tap("Edit")
        XCTAssertTrue(app.buttons["Unpin Person"].firstMatch.exists)
        XCTAssertTrue(app.buttons["Add folder or type"].firstMatch.exists)
        shot("v27-pinned-edit")
        tap("Add folder or type")
        XCTAssertTrue(app.staticTexts["Add to Pinned"].firstMatch.waitForExistence(timeout: 3))
        // By their whole labels: the home behind the sheet has a "Meeting, 2 notes" and a Done of its own.
        app.buttons["Meeting"].firstMatch.tap()
        p(0.8)
        shot("v27-pin-picker")
        app.navigationBars["Add to Pinned"].buttons["Done"].tap()
        p(1.2)
        XCTAssertTrue(app.buttons["Unpin Meeting"].firstMatch.waitForExistence(timeout: 3), "the picked type is pinned")
        tap("Unpin Meeting")
        XCTAssertFalse(app.buttons["Unpin Meeting"].firstMatch.exists)
        tap("Done")
        XCTAssertFalse(app.buttons["Unpin Person"].firstMatch.exists, "its rows are places again")
        XCTAssertFalse(app.buttons["Add folder or type"].firstMatch.exists)
    }

    /// The types go in the order they are dragged into, which the vault keeps.
    func testTypesArePutInOrder() {
        let types = app.descendants(matching: .any)["home-types"].firstMatch, label = app.descendants(matching: .any)["home-types-label"].firstMatch
        func reveal() {
            for _ in 0..<6 where !(types.exists && types.frame.maxY < app.barFadeTop) { app.swipeUp(velocity: .slow) }
            p(0.8)
        }
        func type(_ name: String) -> XCUIElement { types.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(name), ")).firstMatch }
        /// Two to a row, from the left.
        func isBefore(_ one: XCUIElement, _ other: XCUIElement) -> Bool { (one.frame.minY, one.frame.minX) < (other.frame.minY, other.frame.minX) }
        reveal()
        XCTAssertTrue(isBefore(type("Book"), type("Meeting")), "by name until moved")
        label.buttons["Edit"].tap()
        p(0.8)
        func moving(_ name: String) -> XCUIElement { app.descendants(matching: .any)["Reorder \(name)"].firstMatch }
        XCTAssertTrue(moving("Meeting").exists)
        shot("types-edit")
        moving("Meeting").press(forDuration: 0.8, thenDragTo: moving("Book"), withVelocity: 200, thenHoldForDuration: 0.4)
        p(1)
        XCTAssertTrue(isBefore(moving("Meeting"), moving("Book")), "it takes the other's place")
        label.buttons["Done"].tap()
        p(0.8)
        XCTAssertFalse(moving("Meeting").exists, "its tiles are places again")
        XCTAssertTrue(type("Meeting").label.hasSuffix("2 notes"), "with their counts")
        app.terminate()
        app.launch()
        app.buttons["Notes"].firstMatch.tap()
        p(1.2)
        reveal()
        XCTAssertTrue(isBefore(type("Meeting"), type("Book")), "the order is kept")
        shot("types-order")
    }

    /// A pin takes the place it is dragged to. A type let go outside the tiles
    /// stays where it was, also when a pin is dragged over the types after it.
    func testADragLetGoOutsideMovesNothingLater() {
        let types = app.descendants(matching: .any)["home-types"].firstMatch, label = app.descendants(matching: .any)["home-types-label"].firstMatch
        func moving(_ name: String) -> XCUIElement { app.descendants(matching: .any)["Reorder \(name)"].firstMatch }
        func order() -> [String] {
            ["Book", "Meeting", "Person", "Project"].sorted { (moving($0).frame.minY, moving($0).frame.minX) < (moving($1).frame.minY, moving($1).frame.minX) }
        }
        app.buttons["Edit"].firstMatch.tap()
        p(0.8)
        /// The tile under the x on its corner.
        func pin(_ name: String) -> XCUICoordinate {
            app.buttons["Unpin \(name)"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: -70, dy: 40))
        }
        func place(_ name: String) -> CGPoint { app.buttons["Unpin \(name)"].firstMatch.frame.origin }
        XCTAssertLessThan(place("Daily").x, place("Projects").x)
        pin("Projects").press(forDuration: 0.8, thenDragTo: pin("Daily"), withVelocity: 200, thenHoldForDuration: 0.4)
        p(1)
        XCTAssertLessThan(place("Projects").x, place("Daily").x, "a pin takes the other's place")
        for _ in 0..<30 where !(types.exists && types.frame.minY + 40 < app.barFadeTop) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)), withVelocity: .slow, thenHoldForDuration: 0.1)
            p(0.6)
        }
        label.buttons["Edit"].tap()
        p(0.8)
        let before = order()
        moving("Meeting").press(forDuration: 0.8, thenDragTo: label.buttons["Done"], withVelocity: 200, thenHoldForDuration: 0.4)
        p(1)
        XCTAssertEqual(order(), before, "let go on the heading")
        shot("types-drag-outside")
        XCTAssertGreaterThan(place("Project").y, 40, "the pin is still on the screen")
        pin("Project").press(forDuration: 0.8, thenDragTo: moving("Book").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), withVelocity: 200, thenHoldForDuration: 0.6)
        p(1)
        shot("types-pin-over")
        XCTAssertEqual(order(), before, "a pin over the types moves none")
    }

    func testSearchOpensAndCancelIsTheHomeAgain() {
        tap("Search notes", 1.5)
        let field = app.textFields.matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3), "search is focused")
        app.typeText("Atlas")
        p(1)
        shot("v27-home-search")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Pinned"].firstMatch.isHittable, "Cancel is the home again")
    }

    func testFolderActionsPin() {
        tap("Projects, 3 notes")
        tap("More", 0.8)
        tap("Folder actions…")
        XCTAssertTrue(app.buttons["Unpin"].firstMatch.waitForExistence(timeout: 3))
        shot("v27-folder-pin")
        tap("Unpin")
        tap("Back")
        XCTAssertFalse(app.buttons["Projects, 3 notes"].firstMatch.exists, "unpinned from the home")
    }

    /// A day pinned on the Mac stands in the Pinned card under its date and
    /// opens the day; Edit unpins it.
    func testAPinnedDayOpensItsDay() throws {
        let day = URL(fileURLWithPath: try XCTUnwrap(env["KORE_VAULT"])).appendingPathComponent("daily/2026-02-03.md")
        try FileManager.default.createDirectory(at: day.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "---\npinned: true\n---\nThe day we chose Lisbon.\n".write(to: day, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: day) }
        app.terminate()
        app.launch()
        tap("Notes")
        XCTAssertTrue(row("Tue, February 3rd, 2026").waitForExistence(timeout: 10), "the pinned day shows under its date")
        shot("pinned-day")
        tap("Tue, February 3rd, 2026")
        XCTAssertTrue(app.staticTexts["Tuesday, February 3"].firstMatch.waitForExistence(timeout: 5), "the row opens the day")
        shot("pinned-day-open")
        tap("Notes")
        tap("Edit")
        tap("Unpin Tue, February 3rd, 2026")
        XCTAssertFalse(try String(contentsOf: day, encoding: .utf8).contains("pinned"), "the day's file says so")
        tap("Done")
        XCTAssertFalse(row("Tue, February 3rd, 2026").exists, "unpinned, it leaves the card")
    }

    /// The daily folder counts its days and lists them; a day's row opens the
    /// day and offers no Move or Delete.
    func testTheDailyFolderListsItsDays() throws {
        let folder = URL(fileURLWithPath: try XCTUnwrap(env["KORE_VAULT"])).appendingPathComponent("daily")
        let day = folder.appendingPathComponent("2026-02-03.md")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "The day we chose Lisbon.\n".write(to: day, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: day) }
        let days = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".md") }.count
        app.terminate()
        app.launch()
        tap("Notes")
        let counted = "Daily, \(days) \(days == 1 ? "note" : "notes")"
        XCTAssertTrue(app.buttons[counted].waitForExistence(timeout: 10), "the folder counts its days: \(counted)")
        tap(counted)
        // Each text of a row that swipes is a button.
        let title = app.buttons["Tuesday, February 3"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the folder lists its days")
        shot("daily-folder")
        title.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Copy link"].firstMatch.waitForExistence(timeout: 3), "the day's menu")
        XCTAssertFalse(app.buttons["Move to Trash"].exists, "a day is not deleted from here")
        XCTAssertFalse(app.buttons["Move to…"].exists, "nor moved")
        shot("daily-folder-menu")
        app.buttons["Open"].firstMatch.tap()
        p(1.2)
        XCTAssertTrue(app.buttons["Daily"].firstMatch.isSelected, "the row opens the day")
        shot("daily-folder-open")
    }
}
