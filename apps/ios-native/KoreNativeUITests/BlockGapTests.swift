import XCTest

/// Room around an X post's card, on the real app (Mario 2026-12-20: "Perché
/// non posso mettere uno spazio tra questi blocchi? In particolare prima del
/// post x"): Return at the card's end starts the next item under it, and an
/// empty line made above the card stays once the caret leaves it
/// (EditorCore/BlockGaps, Tauri's K blank lines = 1 break + K-1 empty lines).
/// The vault needs nothing: the test writes `Gaps.md`.
final class BlockGapTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var path: String { (env["KORE_VAULT"] ?? "") + "/Gaps.md" }
    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private static let note = "# Gaps\n\n- [@brian_armstrong](https://x.com/brian_armstrong/status/1) [[X posts]]\n"
        + "- **Sahil Bloom** [@SahilBloom](https://x.com/SahilBloom) [19 Dec 2025](https://x.com/SahilBloom/status/2) [[X posts]]\n\n"
        + "  > So much of success comes down to just being someone who cares."

    override func setUp() {
        continueAfterFailure = false
        try? Self.note.write(toFile: path, atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-editor.textSize", "17"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        p(1.2)
        app.open(URL(string: "korenative://open?path=Gaps.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        p(1.8)
    }

    private var file: String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }

    private func waitForFile(_ predicate: (String) -> Bool) -> Bool {
        for _ in 0..<30 where !predicate(file) { p(0.3) }
        return predicate(file)
    }

    private func tap(_ x: CGFloat, _ y: CGFloat) {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)).tap()
        p(0.8)
    }

    /// Judged on Safari itself: its first start on a new simulator outlasts
    /// ten seconds, and the app under it may be suspended by the time it is asked.
    private func safariOpens() -> Bool {
        XCUIApplication(bundleIdentifier: "com.apple.mobilesafari").wait(for: .runningForeground, timeout: 30)
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    /// The first body line, under the title (BlockTests' row 1).
    private var firstRow: CGFloat { CGFloat(Double(env["KORE_ROW_1"] ?? "") ?? 197) }
    /// The note's `# ` title line, above it.
    private var titleRow: CGFloat { firstRow - 50 }

    func testAnEmptyLineAboveTheCardStays() {
        shot("gaps-before")
        // The caret at the end of the bullet above the card.
        tap(380, firstRow)
        // A simulator's first keyboard can take seconds on a slow Mac.
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15), "a tap beside the words brings the keyboard")
        app.typeKey(.rightArrow, modifierFlags: .command)
        app.typeText("\n")
        XCTAssertTrue(waitForFile { $0.contains("[[X posts]]\n- \n- **Sahil") }, "Return makes the next item: \(file.debugDescription)")
        // Return on the empty item ends the list: an empty line that shows.
        app.typeText("\n")
        XCTAssertTrue(waitForFile { $0.contains("[[X posts]]\n\n\n- **Sahil") }, "two blank lines: the break and the empty line: \(file.debugDescription)")
        // The caret leaves (to the title; low taps would hit the keyboard):
        // the empty line stays on the page and in the file.
        tap(380, titleRow)
        p(1)
        XCTAssertTrue(file.contains("[[X posts]]\n\n\n- **Sahil"), "the empty line is kept: \(file.debugDescription)")
        shot("gaps-space-before-card")
    }

    /// Out of a list with Backspace, an empty line, a word:
    /// the word stays on the line the caret was on, and so does the caret once
    /// it is deleted. NotePageStackTests measures the lines; here the real
    /// keyboard, the file and the pictures.
    func testAWordAfterAnEmptyLineStaysThere() throws {
        let steps = path.replacingOccurrences(of: "Gaps.md", with: "Steps.md")
        try "# Steps\n\n- Water the basil\n- Call the harbour".write(toFile: steps, atomically: true, encoding: .utf8)
        func holds(_ end: String) -> Bool {
            for _ in 0..<30 {
                if (try? String(contentsOfFile: steps, encoding: .utf8))?.hasSuffix(end) == true { return true }
                p(0.3)
            }
            return false
        }
        app.open(URL(string: "korenative://open?path=Steps.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS 'harbour'")).firstMatch.waitForExistence(timeout: 5))
        p(1.5)
        tap(200, firstRow + 34)
        app.typeKey(.rightArrow, modifierFlags: .command)
        app.typeText("\n")
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        app.typeText("\n")
        // The caret is lit until a second after its last move.
        p(0.3)
        shot("gaps-steps-empty")
        app.typeText("M")
        XCTAssertTrue(holds("harbour\n\n\nM"), "one empty line, then the word")
        shot("gaps-steps-letter")
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        p(0.3)
        shot("gaps-steps-deleted")
        app.typeText("Marina")
        XCTAssertTrue(holds("harbour\n\n\nMarina"), "typed again in the same place")
    }

    func testReturnUnderThePostStartsALine() {
        // The note ends with the post: a tap on the empty page under it asks
        // for a line there.
        tap(200, firstRow + 270)
        shot("gaps-return-under-card")
        // The file is checked once the new item has words.
        app.typeText("Next link")
        XCTAssertTrue(waitForFile { $0.hasSuffix("cares.\n\nNext link") }, "a line of its own under the post, not a new quote line: \(file.debugDescription)")
        shot("gaps-after-card")
    }

    /// Two saved posts in a row (Mario 2026-12-22: "i post di X uno dopo
    /// l'altro si toccano"), for the eye: SavedPostTests measures the gap.
    func testTwoPostsInARowStandApart() throws {
        let photo = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("assets/two-posts-photo.png")
        try FileManager.default.createDirectory(at: photo.deletingLastPathComponent(), withIntermediateDirectories: true)
        let size = CGSize(width: 900, height: 1200)
        try UIGraphicsImageRenderer(size: size).pngData {
            UIColor.systemTeal.setFill(); $0.fill(CGRect(origin: .zero, size: size))
            UIColor.white.setFill(); $0.cgContext.fillEllipse(in: CGRect(x: 250, y: 400, width: 400, height: 400))
        }.write(to: photo)
        let post = { (name: String, id: Int) in
            "- **\(name)** [@\(name.lowercased())](https://x.com/\(name.lowercased())) [19 Dec 2026](https://x.com/\(name.lowercased())/status/\(id)) [[X posts]]\n\n  > Small tools beat big plans.\n"
        }
        try "# Two posts\n\nA line above.\n\n## Links\n\(post("Ada", 1))\(post("Grace", 2))  >\n  > ![](assets/two-posts-photo.png)\n"
            .write(toFile: path.replacingOccurrences(of: "Gaps.md", with: "Two posts.md"), atomically: true, encoding: .utf8)
        app.open(URL(string: "korenative://open?path=Two%20posts.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS 'Grace'")).firstMatch.waitForExistence(timeout: 5), "the note with both posts opens")
        p(2)
        shot("gaps-two-posts")
        // Each held whole by its highlight. The swipe on the line above starts it.
        let line = app.coordinate(withNormalizedOffset: .zero)
        line.withOffset(CGVector(dx: 300, dy: firstRow))
            .press(forDuration: 0.02, thenDragTo: line.withOffset(CGVector(dx: 150, dy: firstRow)), withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(app.buttons["Done, 1 block selected"].firstMatch.waitForExistence(timeout: 4), "the swipe selected the line")
        for words in ["Ada", "Grace", "A line above"] {
            let mark = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'block-mark' AND label CONTAINS %@", words)).firstMatch
            XCTAssertTrue(mark.waitForExistence(timeout: 3), "\(words) is a block")
            mark.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
            p(0.4)
        }
        XCTAssertTrue(app.buttons["Done, 2 blocks selected"].firstMatch.waitForExistence(timeout: 4), "both posts, not the line")
        p(0.6)
        shot("gaps-two-posts-selected")
    }

    /// A saved post is one closed block (Mario 2026-12-22): a line under it, a
    /// line between two, Backspace selects it, Edit text changes its words, a
    /// tap opens it on X.
    func testAPostIsAClosedBlock() throws {
        let post = { (name: String, id: Int) in
            "- **\(name)** [@\(name.lowercased())](https://x.com/\(name.lowercased())) [19 Dec 2026](https://x.com/\(name.lowercased())/status/\(id)) [[X posts]]\n\n  > Small tools beat big plans.\n"
        }
        let closed = path.replacingOccurrences(of: "Gaps.md", with: "Closed.md")
        try "# Closed\n\nA line above.\n\n\(post("Ada", 1))\(post("Grace", 2))".write(toFile: closed, atomically: true, encoding: .utf8)
        func holds(_ words: String) -> Bool {
            for _ in 0..<30 {
                if (try? String(contentsOfFile: closed, encoding: .utf8))?.contains(words) == true { return true }
                p(0.3)
            }
            return false
        }
        app.open(URL(string: "korenative://open?path=Closed.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS 'Grace'")).firstMatch.waitForExistence(timeout: 5))
        p(1.5)
        shot("post-closed")
        // The empty page under the last post.
        tap(200, firstRow + 370)
        app.typeText("Under")
        XCTAssertTrue(holds("Grace") && holds("plans.\n\nUnder"), "a line under the post")
        let back = XCUIKeyboardKey.delete.rawValue
        let ring = app.descendants(matching: .any).matching(identifier: "selected-post").firstMatch
        /// The end of the note and what is selected, for a failure to tell.
        func state() -> String {
            let note = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Ada'")).firstMatch
            let probe = app.descendants(matching: .any).matching(identifier: "editor-selection").firstMatch
            return "\(String((note.value as? String ?? "no note").suffix(60)).debugDescription), selection \(probe.exists ? "\(probe.value ?? "") at \(probe.frame)" : "a caret"), ring \(ring.exists), keyboard \(app.keyboards.firstMatch.exists)"
        }
        app.typeText(String(repeating: back, count: 6))
        XCTAssertTrue(ring.waitForExistence(timeout: 4), "Backspace under a post selects it: \(state())")
        shot("post-selected")
        // The room above it, between the two.
        tap(200, ring.frame.minY - 4)
        app.typeText("Between")
        XCTAssertTrue(holds("plans.\n\nBetween\n- **Grace"), "a tap between two posts makes a line")
        shot("post-between")
        app.typeText(String(repeating: back, count: 8))
        XCTAssertTrue(ring.waitForExistence(timeout: 4), "and Backspace there selects the one above")
        let card = ring.frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: card.midX, dy: card.maxY - 24)).press(forDuration: 0.9)
        let edit = app.buttons["Edit text"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 4), "a hold opens the post's menu")
        p(0.6)
        shot("post-menu")
        edit.tap()
        let words = app.textViews["post-words"].firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 4), "Edit text opens the words")
        p(0.6)
        app.typeText(" Always.")
        p(0.4)
        shot("post-words")
        app.buttons["post-words-done"].firstMatch.tap()
        XCTAssertTrue(holds("  > Small tools beat big plans. Always.\n"), "the words are in the note")
        p(0.8)
        XCTAssertTrue(ring.exists, "the post stays selected whole")
        XCTAssertTrue(state().contains(" handles= at "), "in its ring alone, with no handles: \(state())")
        shot("post-edited")
        // Anywhere else on the card: the post on X.
        let edited = ring.frame
        tap(card.midX, card.maxY - 24)
        let opened = safariOpens()
        shot("post-opened")
        XCTAssertTrue(opened, "a tap opens the post on X")
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "back in the note")
        p(1.5)
        shot("post-logo")
        // X's logo, in the middle of the byline on the right.
        tap(edited.maxX - 34, edited.minY + 42)
        XCTAssertTrue(safariOpens(), "and so does X's logo")
    }
}
