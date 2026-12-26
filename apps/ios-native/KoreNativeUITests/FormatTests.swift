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
        try? FileManager.default.createDirectory(atPath: (note as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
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

    /// Find in note opens UIKit's find bar with replace; a replace saves.
    func testFindAndReplaceSaves() {
        app.buttons["Note actions"].firstMatch.tap()
        app.buttons["Find in note"].firstMatch.tap()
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

    /// `@` offers notes like `[[`: each chip carries the type's icon and a
    /// "Type · Folder" line, and a pick writes the wikilink.
    func testAtPickerShowsTypeAndFolder() {
        pt(390, 360).tap()
        p(0.8)
        app.typeText("\nAsk @gr")
        let grace = app.buttons["suggestion-Grace Hopper"].firstMatch
        XCTAssertTrue(grace.waitForExistence(timeout: 3), "@ offers the matching note")
        XCTAssertEqual(grace.value as? String, "Person · People", "the chip names the type and the folder")
        p(0.4)
        shot("mention")
        grace.tap()
        waitForText("Ask [[Grace Hopper]]", "a pick writes the wikilink in place of @gr")
    }

    /// The chips for `[[`, `@` and `#` float clear of the keyboard, and the
    /// tools sit back on it once the chips are gone.
    func testSuggestionsFloatAboveTheKeyboard() {
        pt(390, 360).tap()
        p(0.8)
        app.typeText("\nAsk ")
        let hide = app.buttons["format-dismiss"].firstMatch
        XCTAssertTrue(hide.waitForExistence(timeout: 3), "the tools are over the keyboard")
        // The tools rest on the keyboard: their bottom edge is its top.
        let keyboard = hide.frame.maxY
        for (typed, tag) in [("[[a", "link"), ("@gr", "at"), ("#", "tag")] {
            app.typeText(typed)
            let chip = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'suggestion-'")).firstMatch
            XCTAssertTrue(chip.waitForExistence(timeout: 3), "\(typed) offers suggestions")
            p(0.5)
            shot("chips-\(tag)")
            XCTAssertEqual(chip.frame.maxY, keyboard - 8, accuracy: 1, "\(typed): the chips keep 8 pt from the keyboard")
            XCTAssertEqual(chip.frame.minX, 8, accuracy: 1, "\(typed): the first chip starts at the margin")
            app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: typed.count))
            XCTAssertTrue(chip.waitForNonExistence(timeout: 3), "the chips go with the query")
            p(0.5)
            XCTAssertEqual(hide.frame.maxY, keyboard, accuracy: 1, "the tools are back on the keyboard")
        }
    }

    /// Selected words, then Link: the sheet opens on the words; a note turns
    /// them into `[[Note|words]]`.
    func testLinkSelectionToANote() {
        selectBeta()
        let link = app.buttons["format-webLink"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 3), "the format tools include Link selection")
        XCTAssertEqual(link.label, "Link selection")
        link.tap()
        let field = app.textFields["link-search"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3), "the Link sheet opens")
        XCTAssertEqual(field.value as? String, "beta", "the search starts from the selected words")
        app.buttons["Clear"].firstMatch.tap()
        field.typeText("Ada")
        let ada = app.buttons["link-note-Ada Lovelace"].firstMatch
        XCTAssertTrue(ada.waitForExistence(timeout: 3), "the note is offered")
        p(0.5)
        shot("link-sheet")
        ada.tap()
        waitForText("Ship the [[Ada Lovelace|beta]] to", "the words become an aliased wikilink")
    }

    /// A bare domain in the Link sheet offers the web page first, with https.
    func testLinkSelectionToAWebPage() {
        selectBeta()
        app.buttons["format-webLink"].firstMatch.tap()
        let field = app.textFields["link-search"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3), "the Link sheet opens")
        app.buttons["Clear"].firstMatch.tap()
        field.typeText("example.com")
        let web = app.buttons["link-web"].firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 3), "a domain offers Link to web page")
        p(0.4)
        shot("link-web")
        web.tap()
        waitForText("Ship the [beta](https://example.com) to", "the words become a Markdown link")
    }

    /// A copy from a web page pastes as Markdown: heading, list, bold, link.
    func testRichPasteBecomesMarkdown() {
        UIPasteboard.general.items = [["public.html": "<h2>Packing</h2><ul><li><b>Passport</b></li><li>See <a href=\"https://example.com/guide\">the guide</a></li></ul>"]]
        pt(390, 360).tap()
        p(0.8)
        app.typeText("\n")
        pt(60, 395).press(forDuration: 1.0)
        let paste = app.menuItems["Paste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 3), "the edit menu offers Paste")
        paste.tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Paste"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        waitForText("## Packing\n\n- **Passport**\n- See [the guide](https://example.com/guide)", "the web copy arrives as Markdown")
        p(0.6)
        shot("rich-paste")
    }
}
