import XCTest

/// Obsidian's marks on the real app (NoteMarks): a task's state by its
/// box, a hold on the box for its states, `%%comments%%` out of sight and a
/// `[^1]` footnote; and marks inside marks, a callout's title and a divider. The rows sit at `KORE_ROW_<n>` points from the top and
/// the boxes at `KORE_BOX_X` (defaults fit an iPhone 17 Pro, as BlockTests).
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/NoteMarksFlowTests
final class NoteMarksFlowTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private let note = "# Marks flow\n\n- [/] Write the landing\n- [-] Launch on Product Hunt\n- [>] Video demo\n- [ ] Ship it %%ask about the budget%%\n\nKore ships in January.[^1]\n\n[^1]: After the beta.\n"

    private let trip = "# Trip flow\n\n> [!tip] Booked [[2031-03-04]] with [[Ada Moss|Ada]]\n> Trains on [[2031-03-05]], see [the guide](https://example.com/guide).\n\n*\"Pack **light** and leave early\"*\n\nSome **bold with *both* inside** it.\n\n---\n\nAfter the line.\n"

    override func setUp() {
        continueAfterFailure = false
        try? note.write(toFile: vault + "/Marks flow.md", atomically: true, encoding: .utf8)
        try? trip.write(toFile: vault + "/Trip flow.md", atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        p(1.2)
    }

    private func open(_ path: String) {
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        app.open(URL(string: "korenative://open?path=\(path)")!)
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        p(1.8)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private func row(_ n: Int) -> CGFloat {
        CGFloat(Double(env["KORE_ROW_\(n)"] ?? "") ?? [0, 197, 231, 263, 297][n])
    }

    private var boxX: CGFloat { CGFloat(Double(env["KORE_BOX_X"] ?? "") ?? 30) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    private var file: String { (try? String(contentsOfFile: vault + "/Marks flow.md", encoding: .utf8)) ?? "" }

    private func waitForFile(_ ok: (String) -> Bool) -> Bool {
        for _ in 0..<25 where !ok(file) { p(0.3) }
        return ok(file)
    }

    func testHoldABoxPicksItsStateAndATapReopensADroppedOne() {
        open("Marks%20flow.md")
        shot("marks")
        // A hold on the in-progress box: its states, then Deferred.
        pt(boxX, row(1)).press(forDuration: 0.7)
        let deferred = app.menuItems["Deferred"].firstMatch
        let shown = deferred.waitForExistence(timeout: 3)
        XCTAssertTrue(shown, "a hold on a box shows its states")
        XCTAssertFalse(app.menuItems["In progress"].exists, "the state it already has is left out")
        shot("marks-menu")
        deferred.tap()
        XCTAssertTrue(waitForFile { $0.contains("- [>] Write the landing") }, "the picked state is written: \(file)")
        // A tap on the dropped task's box opens it again.
        pt(boxX, row(2)).tap()
        XCTAssertTrue(waitForFile { $0.contains("- [ ] Launch on Product Hunt") }, "a tap reopens a dropped task: \(file)")
        XCTAssertTrue(file.contains("%%ask about the budget%%"), "the comment stays in the file")
        p(0.6)
        shot("marks-after")
        // A hold on the task's words is the block's: its menu, not the states.
        pt(200, row(3)).press(forDuration: 1.0)
        XCTAssertTrue(app.descendants(matching: .any)["block-hold-menu"].firstMatch.waitForExistence(timeout: 3), "a hold on the words brings the block's menu")
        XCTAssertFalse(app.menuItems["Deferred"].exists, "and not the states")
        shot("marks-block-menu")
    }

    /// The look is in the shots; what each mark hides is in EditorUIRowsBTests.
    func testACalloutTitleNestedMarksAndADividerRead() {
        open("Trip%20flow.md")
        let editor = app.textViews.matching(NSPredicate(format: "value CONTAINS 'leave early'")).firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5), "the note opens")
        shot("trip")
        XCTAssertEqual(try? String(contentsOfFile: vault + "/Trip flow.md", encoding: .utf8), trip, "opening it changes nothing on disk")
    }
}
