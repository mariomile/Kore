import XCTest

/// Spacing and alignment by Apple's HIG (device feedback 2026-12-09,
/// bench/feedback/2026-12-09/native-029-pinned-spacing.png): every screen
/// keeps one screen margin, the text in a card starts on one leading edge,
/// and a section label lines up with the content of the card under it.
///
///     KORE_VAULT=<synthetic vault> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/KeylineTests
final class KeylineTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }

    private func launch() {
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO",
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
    }

    private func assertSameX(_ elements: [XCUIElement], _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let xs = elements.map(\.frame.minX)
        guard let first = xs.first else { return }
        XCTAssertTrue(xs.allSatisfy { abs($0 - first) <= 0.5 }, "\(message): \(xs)", file: file, line: line)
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
        launch()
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
