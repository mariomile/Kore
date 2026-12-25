import XCTest

/// Tauri's phone folds a typed note's properties (note-field-summary.tsx,
/// pair 03-note-typed): one line of pills and a chevron that opens the
/// full panel. Run on bench/make-types-vault.py's vault (Atlas is a project).
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/PropertiesFoldTests
final class PropertiesFoldTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    func testPropertiesStartFoldedAndOpen() {
        app.open(URL(string: "korenative://open?path=Active/Projects/Atlas/Atlas.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }

        let summary = app.buttons["properties-summary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 6), "a typed note opens with its properties folded")
        XCTAssertTrue((summary.value as? String ?? "").contains("Project"), "the folded line names the type")
        XCTAssertFalse(app.buttons["add-property"].exists, "the panel stays closed")
        p(0.6)
        shot("v313-properties-folded")

        summary.tap()
        XCTAssertTrue(app.buttons["add-property"].firstMatch.waitForExistence(timeout: 3), "the chevron opens the panel")
        XCTAssertFalse(app.buttons["properties-summary"].exists)
        p(0.6)
        shot("v313-properties-open")

        // The title's own chevron, just after its last word (Mario, 15 Dec):
        // it folds the properties and leaves the note's text where it is.
        // Drawn in the text, so it is tapped where it draws: the title is the
        // line above the type pills.
        let page = app.textViews.firstMatch.frame
        let words = ("Atlas" as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 28, weight: .semibold)]).width
        let pills = app.buttons["Add a type or a tag"].firstMatch.frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: page.minX + 16 + words + 20, dy: pills.minY - 22)).tap()
        XCTAssertTrue(app.buttons["properties-summary"].firstMatch.waitForExistence(timeout: 3), "the panel folds back")
        XCTAssertFalse(app.buttons["add-property"].exists)
        XCTAssertTrue((app.textViews.firstMatch.value as? String ?? "").contains("A new onboarding"), "the text stays")
        p(0.6)
        shot("v323-title-chevron-folded")
    }

    /// A value wider than the screen is cut short in its row: the icons keep
    /// the title's edge and nothing runs off the right.
    func testWideValuesStayOnThePage() throws {
        let vault = (env["KORE_VAULT"] ?? "/nonexistent") + "-wide"
        try? FileManager.default.removeItem(atPath: vault)
        try FileManager.default.createDirectory(atPath: vault + "/tags", withIntermediateDirectories: true)
        let fields = """
        agent: grok-bot
        date: 2026-12-16
        started: 2026-12-16T08:32:41Z
        ended: 2026-12-16T08:33:02Z
        duration_min: 0
        by: user
        touched: "[[Home Plan]]"
        description: \(String(repeating: "A long account of what the agent did. ", count: 8))
        runs: ["2026-12-16T08:32:41Z grok-bot append_to_note Notes/Home/Home Plan.md with three new lines", short, second]
        """
        try "---\ntype: episode\n\(fields)\n---\n# Loose\n\nText.\n".write(toFile: vault + "/Loose.md", atomically: true, encoding: .utf8)
        try "---\ntags: [episode]\n\(fields)\n---\n# Typed\n\nText.\n".write(toFile: vault + "/Typed.md", atomically: true, encoding: .utf8)
        try "---\nkore: tag\nproperties:\n  - name: Runs\n    key: runs\n    type: multiselect\n---\n# Episode\n".write(toFile: vault + "/tags/episode.md", atomically: true, encoding: .utf8)

        continueAfterFailure = true
        for note in ["Loose", "Typed"] {
            app.terminate()
            app.launchArguments[1] = vault
            app.launch()
            _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
            app.open(URL(string: "korenative://open?path=\(note).md")!)
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
            if allow.waitForExistence(timeout: 2) { allow.tap() }
            let summary = app.buttons["properties-summary"].firstMatch
            if note == "Typed" {
                XCTAssertTrue(summary.waitForExistence(timeout: 6))
                shot("v325-properties-wide-folded")
                summary.tap()
            }
            let runs = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'runs, '")).firstMatch
            XCTAssertTrue(runs.waitForExistence(timeout: 6), note)
            if note == "Typed" { app.buttons.matching(NSPredicate(format: "label ENDSWITH 'not in Episode'")).firstMatch.tap() }
            p(0.6)
            shot("v325-properties-wide-\(note.lowercased())")
            let screen = app.frame
            for row in app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'runs' OR label BEGINSWITH 'description' OR label BEGINSWITH 'agent'")).allElementsBoundByIndex {
                XCTAssertGreaterThanOrEqual(row.frame.minX, 16, "\(note): \(row.label.prefix(30))")
                XCTAssertLessThanOrEqual(row.frame.maxX, screen.maxX - 16, "\(note): \(row.label.prefix(30))")
            }
        }
    }
}
