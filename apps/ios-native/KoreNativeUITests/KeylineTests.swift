import XCTest

/// Spacing and alignment by Apple's HIG (device feedback 2026-12-09,
/// bench/feedback/2026-12-09/native-029-pinned-spacing.png): every screen
/// keeps one screen margin, the text in a card starts on one leading edge,
/// and a section label lines up with the content of the card under it.
/// `testWalk` shoots each main screen and writes the frames of its texts
/// and buttons to `$KORE_SHOTS/<screen>-<scheme>.json`; the other tests
/// assert the keylines.
///
///     KORE_VAULT=<synthetic vault> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/KeylineTests
final class KeylineTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }

    private func launch(folders: Bool = true) {
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", folders ? "YES" : "NO",
                               "-editor.textSize", "17", "-appearance.theme", scheme]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10))
        p(1.5)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    /// The copy on screen (pagers keep neighbours alive off to the sides).
    private func onScreen(_ query: XCUIElementQuery, _ label: String) -> XCUIElement? {
        let width = app.frame.width
        // The tightest frame: a row's own label rather than the row holding it.
        return query.matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex
            .filter { $0.exists && $0.frame.minX >= 0 && $0.frame.maxX <= width + 1 && $0.frame.width > 0 }
            .min { $0.frame.width < $1.frame.width }
    }

    private func text(_ label: String) -> XCUIElement {
        guard let element = onScreen(app.staticTexts, label) else {
            XCTFail("no text \(label) on screen")
            return app.staticTexts[label]
        }
        return element
    }

    private func shoot(_ screen: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(screen)-\(scheme).png"))
        // The frame dump takes a minute a screen: only when asked for.
        guard env["KORE_DUMP"] != nil else { return }
        var rows: [[String: Any]] = []
        for (kind, query) in [("text", app.staticTexts), ("button", app.buttons), ("field", app.textFields)] {
            for element in query.allElementsBoundByIndex where element.exists {
                let f = element.frame
                guard f.width > 0, f.minX > -1, f.maxX < app.frame.width + 1, f.minY > -1, f.maxY < app.frame.height + 1 else { continue }
                rows.append(["kind": kind, "label": element.label, "x": f.minX, "y": f.minY, "w": f.width, "h": f.height])
            }
        }
        if let data = try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: "\(dir)/\(screen)-\(scheme).json"))
        }
    }

    private func assertSameX(_ elements: [XCUIElement], _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let xs = elements.map(\.frame.minX)
        guard let first = xs.first else { return }
        XCTAssertTrue(xs.allSatisfy { abs($0 - first) <= 0.5 }, "\(message): \(xs)", file: file, line: line)
    }

    private func back() {
        let custom = app.buttons["Back"].firstMatch
        if custom.exists, custom.isHittable { custom.tap() } else if app.navigationBars.buttons.firstMatch.exists { app.navigationBars.buttons.firstMatch.tap() }
        p(0.8)
    }

    // MARK: The walk

    func testWalk() {
        launch()
        app.buttons["Notes"].firstMatch.tap()
        p(1.5)
        shoot("folders")
        let up = app.buttons["Back"].firstMatch
        if up.exists, up.isHittable { up.tap(); p(1) }
        shoot("notes-home")
        let field = app.textFields["Search anything…"].firstMatch
        if field.exists {
            field.tap()
            p(1.2)
            app.typeText("atlas")
            p(1.5)
            shoot("search")
            // Start again from a clean home, keyboard down.
            launch()
            notesHome()
        }
        if let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All notes'")).allElementsBoundByIndex.first(where: \.isHittable) {
            all.tap()
            p(1.5)
            shoot("all-notes")
            layout("Cards")
            shoot("all-notes-cards")
            layout("List", sheet: "view-sheet")
            back()
        }
        app.buttons["Tasks"].firstMatch.tap()
        p(1.5)
        shoot("tasks")
        app.buttons["Daily"].firstMatch.tap()
        p(1.5)
        shoot("daily")
        onScreen(app.buttons, "Settings")?.tap()
        p(1.5)
        shoot("settings")
        app.swipeUp()
        p(1)
        shoot("settings-lower")
        let about = app.buttons["About Kore"].firstMatch
        if about.waitForExistence(timeout: 1) {
            about.tap()
            p(1.2)
            shoot("about")
            back()
        }
        app.swipeDown()
        p(0.6)
        let cloud = app.buttons["Sync"].firstMatch
        if cloud.waitForExistence(timeout: 1) {
            cloud.tap()
            p(1.5)
            shoot("sync")
            back()
        }
        back()
        app.buttons["Chat"].firstMatch.tap()
        p(1.5)
        shoot("chat")
    }

    func testWalkNote() {
        launch()
        app.open(URL(string: "korenative://open?path=Projects/Atlas%20Launch%20Plan.md")!)
        p(2.5)
        shoot("note")
        // An X post saved with its avatar, and one whose avatar never arrived.
        app.open(URL(string: "korenative://open?path=daily/\(Calendar.current.date(byAdding: .day, value: -1, to: .now)!.formatted(.iso8601.year().month().day())).md")!)
        p(2.5)
        app.swipeUp()
        p(1)
        shoot("xcard")
    }

    /// List or cards, from All notes' View sheet.
    private func layout(_ name: String, sheet: String? = nil) {
        app.buttons["View and filters"].firstMatch.tap()
        p(1.2)
        app.buttons[name].firstMatch.tap()
        p(0.6)
        if let sheet { shoot(sheet) }
        app.buttons["Done"].firstMatch.tap()
        p(1.2)
    }

    // MARK: Keylines

    /// The Notes tab's home (the folder tree may be pushed on top of it).
    private func notesHome() {
        app.buttons["Notes"].firstMatch.tap()
        p(1.2)
        let up = app.buttons["Back"].firstMatch
        if up.exists, up.isHittable { up.tap(); p(1) }
    }

    /// The empty home: "Pinned" and the hint on the card content's edge
    /// (32 pt), where the rows' icons start; row titles on the text edge (68 pt).
    func testNotesHomeKeylines() throws {
        // A vault of one note: no pins, so the empty Pinned card shows.
        let empty = (env["KORE_VAULT"] ?? "/nonexistent") + "-empty"
        try? FileManager.default.removeItem(atPath: empty)
        try FileManager.default.createDirectory(atPath: empty, withIntermediateDirectories: true)
        try "# One\n\nA note.\n".write(toFile: empty + "/One.md", atomically: true, encoding: .utf8)
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", empty, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", scheme]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10))
        p(1.5)
        notesHome()
        let hint = text("Keep the folders and types you open most here.")
        assertSameX([hint, text("Pinned")], "the hint and its title start on different edges")
        // Add folder or type reads as one element: its row starts where All notes' row does.
        let add = app.buttons["Add folder or type"].firstMatch
        let allRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch
        XCTAssertEqual(add.frame.minX, allRow.frame.minX, accuracy: 0.5, "the Add row and All notes start on different edges")
        XCTAssertEqual(text("Pinned").frame.minX, 32, accuracy: 0.5, "Pinned is off the card content's edge")
        XCTAssertEqual(text("All notes").frame.minX, 68, accuracy: 0.5, "All notes is off the text edge")
        shoot("keyline-notes-home-empty")
    }

    /// The home with a pin, and Settings: every row's text on one edge.
    func testHomeAndSettingsKeylines() {
        launch(folders: false)
        notesHome()
        XCTAssertEqual(text("Pinned").frame.minX, 32, accuracy: 0.5)
        XCTAssertEqual(text("All notes").frame.minX, 68, accuracy: 0.5)
        shoot("keyline-notes-home")
        app.buttons["Daily"].firstMatch.tap()
        p(1)
        onScreen(app.buttons, "Settings")?.tap()
        p(1.5)
        let titles = ["Sync", "AI in Kore", "Appearance", "Writing"].compactMap { label in
            app.buttons[label].firstMatch.exists ? app.buttons[label].firstMatch : nil
        }
        XCTAssertFalse(titles.isEmpty)
        // A row is one accessibility element: its frame starts at the row's
        // pressed shape, the same for every row.
        let card = app.buttons["vault-card"].firstMatch
        assertSameX(titles + [card], "the settings rows start on different edges")
        // A row's frame starts at its content: the screen margin and the card's padding.
        XCTAssertEqual(card.frame.minX, 32, accuracy: 0.5, "the settings cards stand on another margin than every other card")
        shoot("keyline-settings")
    }
}
