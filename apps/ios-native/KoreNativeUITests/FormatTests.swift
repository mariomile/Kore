import XCTest

/// Formatting from the keyboard bar, the hardware keyboard and the find
/// bar, on the synthetic vault's `Research/Launch notes.md`. Writes
/// `$KORE_SHOTS/format-<tag>-<light|dark>.png`.
final class FormatTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var note: String { (env["KORE_VAULT"] ?? "") + "/Research/Launch notes.md" }

    override func setUp() {
        continueAfterFailure = false
        // Each test starts from the same note (a replace in one must not leak into the next).
        try? "# Launch notes\n\nShip the beta to early readers this week.\n\nPricing stays simple and fair for everyone.\n\n- Write the announcement\n- Record the demo\n- Tell the waitlist\n\nThe launch date moves if the beta finds a blocker.\n"
            .write(toFile: note, atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        app.open(URL(string: "korenative://open?path=Research/Launch%20notes.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        p(2.5)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/format-\(tag)-\(scheme).png"))
    }

    private var text: String { (try? String(contentsOfFile: note, encoding: .utf8)) ?? "" }

    /// "beta" on the first line, selected the way a person does: a double tap.
    private func selectBeta() {
        pt(97, 197).doubleTap()
        p(1)
    }

    private func waitForText(_ needle: String, _ message: String) {
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline, !text.contains(needle) { p(0.25) }
        XCTAssertTrue(text.contains(needle), "\(message)\n\(text)")
    }

    /// Selected words turn the bar into format tools; each tap writes the
    /// Markdown, and the tool reads as on while the words have it.
    func testTheBarFormatsTheSelection() {
        selectBeta()
        let bold = app.buttons["format-bold"].firstMatch
        XCTAssertTrue(bold.waitForExistence(timeout: 3), "the format tools replace the line tools while words are selected")
        shot("bar")
        bold.tap()
        waitForText("Ship the **beta** to", "Bold wraps the selection")
        XCTAssertTrue(bold.isSelected, "Bold reads as on while the words are bold")
        shot("bold")
        app.buttons["format-italic"].firstMatch.tap()
        waitForText("Ship the ***beta*** to", "Italic adds one star around bold")
        bold.tap()
        waitForText("Ship the *beta* to", "Bold again takes its two stars off")
        app.buttons["format-highlight"].firstMatch.tap()
        waitForText("Ship the *==beta==* to", "Highlight wraps the selected words inside the stars")
        p(0.5)
        shot("highlight")
    }

    /// Find in Note opens UIKit's find bar with replace; a replace saves.
    func testFindAndReplaceSaves() {
        app.buttons["Note actions"].firstMatch.tap()
        app.buttons["Find in Note"].firstMatch.tap()
        let find = app.searchFields.firstMatch.exists ? app.searchFields.firstMatch : app.textFields["Find"].firstMatch
        XCTAssertTrue(find.waitForExistence(timeout: 3), "the find bar opens")
        p(0.5)
        find.typeText("beta")
        p(0.8)
        shot("find")
        let replace = app.textFields["Replace"].firstMatch
        XCTAssertTrue(replace.waitForExistence(timeout: 2), "the find bar offers replace")
        replace.tap()
        replace.typeText("pilot")
        app.buttons["Replace"].firstMatch.tap()
        waitForText("Ship the pilot to", "a replace reaches the file")
        XCTAssertTrue(text.contains("the beta finds"), "one replace changes one match")
    }
}
