import XCTest

/// A live page as a person meets it on the iPhone: found by name, let in
/// once, read and swept with a finger, and a note opened from it on its line.
/// It runs on a copy of the vault, with someone met every week until three
/// months ago.
final class LivePageFlowTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { (env["KORE_VAULT"] ?? "/nonexistent") + "-pages" }

    override func setUpWithError() throws {
        continueAfterFailure = false
        let files = FileManager.default, root = URL(fileURLWithPath: vault)
        try? files.removeItem(at: root)
        try files.copyItem(atPath: env["KORE_VAULT"] ?? "/nonexistent", toPath: vault)
        func write(_ path: String, _ text: String) throws {
            let url = root.appendingPathComponent(path)
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        for back in 0..<4 {
            let met = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 7 * back - 120, to: Date()))
            let day = met.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
            let filler = String(repeating: "We looked at the numbers.\n\n", count: 30)
            try write("Calls/Flow call \(back + 1).md", "---\ndate: \(day)\ntags: [type/meeting]\n---\n# Flow call \(back + 1)\n\n\(filler)Nadia Flow asked for plan \(back + 1).\n")
        }
        try write("People/Nadia Flow.md", "---\ntags: [type/person]\nrole: Designer\n---\n# Nadia Flow\n\nRuns the studio.\n")
        try write("Pages/Failing.html", #"<!doctype html><meta name="kore:page" content='{"name":"Failing page","reads":{"daily":true}}'><h1>Half a page</h1><script>drawTheRest()</script>"#)
        let people = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../skills/kore-pages/people.html").standardized
        try files.copyItem(at: people, to: root.appendingPathComponent("Pages/People.html"))
    }

    private func launch(_ more: [String] = []) {
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light"] + more
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 15)
        app.buttons["Notes"].firstMatch.tap()
        p(1)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/live-page-\(tag)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    private func words(_ text: String) -> XCUIElement {
        app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
    }

    private func button(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, label + ", ")).firstMatch
    }

    /// Finds the page by name from the Notes tab. It asks once on a device,
    /// and an earlier test may have answered.
    private func open(_ name: String) {
        app.buttons["Search notes"].firstMatch.tap()
        p(1)
        app.typeText(name)
        let row = button(name)
        XCTAssertTrue(row.waitForExistence(timeout: 10), "a page is found by its name")
        shot("search")
        row.tap()
        let yes = app.buttons["Let it read"].firstMatch
        if yes.waitForExistence(timeout: 8) { shot("consent"); yes.tap() }
    }

    func testAPageReadsAndOpensANoteOnItsLine() throws {
        launch()
        open("People to get back to")
        let said = words("Nadia Flow asked for plan 4")
        XCTAssertTrue(said.waitForExistence(timeout: 20), "the page shows who went quiet, and their last words")
        XCTAssertTrue(words("usually every week").exists, "and their rhythm")
        p(1)
        shot("page")

        // A finger along the line goes back through the days, and the page stays.
        let line = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label == 'Nadia Flow in your notes'")).firstMatch
        XCTAssertTrue(line.exists)
        line.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 0.05, thenDragTo: line.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)))
        p(1)
        line.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).press(forDuration: 0.05, thenDragTo: line.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)))
        XCTAssertTrue(words("Nadia Flow asked for plan 1").waitForExistence(timeout: 5), "the line's first day shows what was said then")
        shot("swept")

        // The button, not the line: it says the same words for VoiceOver.
        app.webViews.buttons.matching(NSPredicate(format: "label CONTAINS 'Nadia Flow asked for plan 1'")).firstMatch.tap()
        let note = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Nadia Flow asked for plan 1'")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10), "the note the words are in opens")
        p(0.8)
        shot("note")

        app.buttons["back-history"].firstMatch.tap()
        XCTAssertTrue(words("Nadia Flow asked for plan 1").waitForExistence(timeout: 10), "back finds the page as it was left")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.6)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.6)))
        p(1.5)
        XCTAssertFalse(app.webViews.firstMatch.isHittable, "a swipe from the edge goes back")
    }

    func testAPageIsPinnedAndDeleted() {
        launch()
        open("People to get back to")
        XCTAssertTrue(words("Nadia Flow").waitForExistence(timeout: 20))
        app.buttons["Page actions"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Pin"].firstMatch.waitForExistence(timeout: 5))
        p(0.6)
        shot("menu")
        app.buttons["Pin"].firstMatch.tap()
        p(0.6)
        app.terminate()

        launch()
        let pin = button("People to get back to")
        XCTAssertTrue(pin.waitForExistence(timeout: 10), "it is on the Notes home")
        shot("pinned")
        pin.tap()
        XCTAssertTrue(words("Nadia Flow").waitForExistence(timeout: 20), "let in once, it does not ask again")
        app.buttons["Page actions"].firstMatch.tap()
        app.buttons["Delete"].firstMatch.tap()
        let sure = app.buttons.matching(identifier: "Delete").allElementsBoundByIndex.last
        p(1)
        sure?.tap()
        p(1.5)
        XCTAssertFalse(pin.exists, "a deleted page leaves the home")
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault + "/.trash/People.html"), "and waits in the vault's trash")
    }

    func testAPageThatFailsKeepsWhatItDrewAndSaysSo() {
        launch()
        open("Failing page")
        let problem = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'This page has a problem'")).firstMatch
        XCTAssertTrue(problem.waitForExistence(timeout: 20), "its error is on screen")
        let drawn = words("Half a page")
        XCTAssertTrue(drawn.exists, "over what it managed to draw")
        shot("problem")
        XCTAssertGreaterThan(drawn.frame.minY, app.buttons["Page actions"].firstMatch.frame.maxY, "a page with no style of its own starts under the bar")
        XCTAssertGreaterThan(drawn.frame.height, 24, "in letters the size of the phone's")
    }

    /// The largest text size: nothing cut, one thing under the other.
    func testTheLargestText() {
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        open("People to get back to")
        XCTAssertTrue(words("Nadia Flow").waitForExistence(timeout: 20))
        p(1)
        shot("largest")
    }
}
