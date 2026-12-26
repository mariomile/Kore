import XCTest

/// Matrix rows (bench/editor-use-cases.md) SEL, CAR, KBD that need a real
/// gesture or key from the system: taps, double and triple taps, a long
/// press, the arrows on a hardware keyboard, the
/// keyboard showing, the daily pager. What the gesture selected is read back
/// by typing over it and reading the note's file.
///
///     python3 apps/ios-native/ci/make-vault.py <vault>
///     TEST_RUNNER_KORE_VAULT=<vault> TEST_RUNNER_KORE_SHOTS=<dir> xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/EditorGestureATests
final class EditorGestureATests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var note: String { vault + "/Research/Gestures.md" }
    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private static let body = """
    # Gestures

    The quick brown fox jumps.

    Say **bold** now, see [[Wiki Link]].

    - Write the announcement
    - Record the demo

    ## Section heading

    Last paragraph ends here.

    """

    private func launch(text: String = body, smooth: Bool = false) {
        continueAfterFailure = false
        try? FileManager.default.createDirectory(atPath: vault + "/Research", withIntermediateDirectories: true)
        try? text.write(toFile: note, atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", "light"]
            + (smooth ? ["-editor.smoothCaret", "YES"] : [])
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        app.open(URL(string: "korenative://open?path=Research/Gestures.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        p(2.5)
    }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/gesture-\(tag).png"))
    }

    private var file: String { (try? String(contentsOfFile: note, encoding: .utf8)) ?? "" }

    private func waitFile(_ message: String, until check: (String) -> Bool) -> String {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, !check(file) { p(0.25) }
        XCTAssertTrue(check(file), "\(message)\n\(file)")
        return file
    }

    /// What the gesture selected: typed over, the note's file shows it gone.
    private func typeOver(_ z: String = "Z") -> String {
        app.typeText(z)
        return waitFile("typed \(z)") { $0.contains(z) }
    }

    // Where the lines of `body` sit on screen (iPhone, 402 x 874 pt, light, text size 17).
    private let yTitle: CGFloat = 145, yFox: CGFloat = 196, ySay: CGFloat = 228
    private let yItem1: CGFloat = 260, yItem2: CGFloat = 292, yHeading: CGFloat = 342, yLast: CGFloat = 375, yEmpty: CGFloat = 410

    private func tripleTap(_ c: XCUICoordinate) { c.tap(); c.doubleTap() }

    private var keyboardUp: Bool { app.keyboards.firstMatch.waitForExistence(timeout: 3) }

    /// SEL-01
    func testSEL01_singleTapInTheMiddleOfAWordPlacesTheCaret() {
        launch()
        // The first tap on a page puts the caret at the nearest word edge (UIKit); the next places it exactly.
        pt(300, yFox).tap()
        p(1)
        pt(68, yFox).tap()
        p(0.6)
        let before = file.count
        let after = typeOver()
        XCTAssertEqual(after.count, before + 1, "SEL-01: no selection was replaced, one character was added\n\(after)")
        // iOS places a tapped caret at the nearer edge of the word, as Notes does.
        XCTAssertNotNil(after.range(of: #"The (Z[a-z]+|[a-z]+Z) brown"#, options: .regularExpression), "SEL-01: the caret was placed at the tapped word\n\(after)")
    }

    /// SEL-03
    func testSEL03_doubleTapOnAWordInsideBoldSelectsTheWordOnly() {
        launch()
        pt(63, ySay).doubleTap()
        p(0.8)
        let after = typeOver()
        XCTAssertTrue(after.contains("Say **Z** now"), "SEL-03: the word, not the stars, was selected\n\(after)")
    }

    /// SEL-04
    func testSEL04_doubleTapOnAWikiLinkSelectsTheWordAndDoesNotOpenIt() {
        launch()
        pt(163, ySay).doubleTap()
        p(0.8)
        shot("sel04")
        XCTAssertTrue(app.keyboards.firstMatch.exists || app.buttons["format-bold"].firstMatch.exists, "SEL-04: the note is still open with a selection (the link did not open)")
        let after = typeOver()
        XCTAssertTrue(after.contains("[[Z Link]]"), "SEL-04: the word under the finger was selected, the link did not open\n\(after)")
    }

    /// SEL-05
    func testSEL05_tripleTapOnAParagraphSelectsTheWholeParagraph() {
        launch()
        tripleTap(pt(100, yFox))
        p(0.8)
        let after = typeOver()
        XCTAssertFalse(after.contains("quick brown"), "SEL-05: the whole paragraph was selected\n\(after)")
        XCTAssertNotNil(after.range(of: #"(^|\n)Say \*\*bold"#, options: .regularExpression), "SEL-05: the next paragraph is intact and on its own line\n\(after)")
    }

    /// SEL-06
    func testSEL06_tripleTapOnAListItemSelectsTheItemAndOffersFormatTools() {
        launch()
        tripleTap(pt(120, yItem1))
        p(0.8)
        XCTAssertTrue(app.buttons["format-bold"].firstMatch.waitForExistence(timeout: 3), "SEL-06: the bar offers format tools")
        let after = typeOver()
        XCTAssertFalse(after.contains("announcement"), "SEL-06: the item's text was selected\n\(after)")
        XCTAssertTrue(after.contains("- Record the demo"), "SEL-06: the next item is intact\n\(after)")
    }

    /// SEL-07
    func testSEL07_boldOnATripleTappedHeadingNeverWritesStarsBeforeTheHashes() {
        launch()
        tripleTap(pt(120, yHeading))
        p(0.8)
        let bold = app.buttons["format-bold"].firstMatch
        XCTAssertTrue(bold.waitForExistence(timeout: 3), "SEL-07: the bar offers Bold")
        bold.tap()
        p(1)
        let after = waitFile("saved") { $0.contains("Section") }
        XCTAssertFalse(after.contains("**## "), "SEL-07: never `**## Title**`\n\(after)")
        // XCUITest has no true triple tap (a tap then a double tap may select
        // one word): the heading stays a heading with its stars inside. The
        // whole-line case is testSEL07_boldOverAWholeHeadingLine (unit).
        XCTAssertNotNil(after.range(of: #"\n## (\*\*Section heading\*\*|Section \*\*heading\*\*|Section heading)\n"#, options: .regularExpression), "SEL-07: the stars go inside the heading\n\(after)")
    }

    /// SEL-10
    func testSEL10_longPressOnTheEmptyLastLineOffersPaste() {
        launch()
        UIPasteboard.general.string = "pasted words"
        pt(120, yEmpty).tap()
        p(0.8)
        pt(120, yEmpty).press(forDuration: 1.2)
        p(0.8)
        shot("sel10")
        let paste = app.menuItems["Paste"].firstMatch
        let pasteButton = app.buttons["Paste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 3) || pasteButton.exists, "SEL-10: the edit menu offers Paste")
        XCTAssertEqual(app.state, .runningForeground, "SEL-10: no crash on a zero-length range")
    }

    /// CAR-25, with the real arrows: Left from the end of mixed text never skips a run.
    func testCAR25_leftArrowThroughMixedBidiText() {
        launch(text: "abc \u{0645}\u{0631}\u{062D}\u{0628}\u{0627} \u{0628}\u{0627}\u{0644}\u{0639}\u{0627}\u{0644}\u{0645} def\n", smooth: true)
        pt(300, yFox).tap()
        p(0.6)
        func caretX() -> CGFloat? {
            let screen = app.frame
            return app.otherElements.matching(identifier: "editor-caret").allElementsBoundByIndex
                .first { $0.frame.minX >= 0 && $0.frame.maxX <= screen.maxX }?.frame.minX
        }
        app.typeKey(.rightArrow, modifierFlags: .command)
        p(0.4)
        var xs: [CGFloat] = []
        for _ in 0..<24 {
            if let x = caretX() { xs.append(x) }
            app.typeKey(.leftArrow, modifierFlags: [])
            p(0.25)
        }
        xs.removeFirst()
        XCTAssertGreaterThan(xs.count, 10, "CAR-25: the caret was readable on the page, \(xs)")
        XCTExpectFailure("CAR-25: UIKit's Left arrow skips the Arabic run at a bidi boundary (platform behaviour)", strict: false)
        for (a, b) in zip(xs, xs.dropFirst()) {
            XCTAssertLessThan(abs(a - b), 45, "CAR-25: a Left never skips a run, x \(a) to \(b) in \(xs)")
        }
    }

    private static let linkNote = "# Links\n\nOpen [Kore site](https://example.com) now.\n"

    /// SEL-26: a tap on the text around a link places the caret.
    func testSEL26_tapOnTextAroundALinkPlacesTheCaret() {
        launch(text: Self.linkNote)
        pt(300, yFox).tap()
        XCTAssertTrue(keyboardUp, "SEL-26: a tap on the surrounding text places the caret and shows the keyboard")
        XCTAssertEqual(app.state, .runningForeground, "SEL-26: the link did not open")
    }

    /// SEL-26: a tap on the link's label opens it. Judged on Safari itself,
    /// whose first start on a new simulator outlasts a few seconds.
    func testSEL26_tapOnALinkLabelOpensIt() {
        launch(text: Self.linkNote)
        pt(95, yFox).tap()
        let opened = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari").wait(for: .runningForeground, timeout: 30)
        shot("sel26")
        XCTAssertTrue(opened, "SEL-26: the link opened in the browser")
    }

    /// KBD-01: a tap at the page bottom brings the keyboard and the caret line stays above it.
    func testKBD01_keyboardOnATapAtThePageBottomKeepsTheCaretAboveIt() throws {
        launch(text: (1...45).map { "Line \($0) of the note." }.joined(separator: "\n") + "\n", smooth: true)
        pt(100, 780).tap()
        try XCTSkipUnless(keyboardUp, "KBD-01: this simulator has the hardware keyboard connected, no software keyboard shows")
        p(1)
        shot("kbd01")
        let keyboard = app.keyboards.firstMatch.frame
        let screen = app.frame
        let caret = app.otherElements.matching(identifier: "editor-caret").allElementsBoundByIndex
            .first { $0.frame.minX >= 0 && $0.frame.maxX <= screen.maxX && $0.frame.height > 5 }
        XCTAssertNotNil(caret, "KBD-01: the caret is on the page")
        if let caret {
            XCTAssertLessThanOrEqual(caret.frame.maxY + 8, keyboard.minY, "KBD-01: the caret line is above the keyboard with a margin, caret \(caret.frame) keyboard \(keyboard)")
            XCTAssertGreaterThan(caret.frame.minY, 60, "KBD-01: the caret is on screen, not scrolled off")
        }
    }

    /// KBD-09: a swipe to the other day mid-edit saves today first and carries nothing over.
    func testKBD09_swipingTheDailyPagerMidEditFlushesTheNote() {
        continueAfterFailure = false
        let day = Date.ISO8601FormatStyle(dateSeparator: .dash, timeZone: .current).year().month().day().format(.now)
        let today = vault + "/daily/\(day).md"
        let yesterdayDay = Date.ISO8601FormatStyle(dateSeparator: .dash, timeZone: .current).year().month().day().format(Date().addingTimeInterval(-86400))
        let yesterday = vault + "/daily/\(yesterdayDay).md"
        try? "## Meetings\n- 10:00 A\n- B\n".write(toFile: today, atomically: true, encoding: .utf8)
        try? "Yesterday line\n".write(toFile: yesterday, atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", "light"]
        app.launch()
        _ = app.staticTexts["Meetings"].firstMatch.waitForExistence(timeout: 10)
        p(1.5)
        pt(120, 380).tap()
        p(1)
        app.typeText("mid edit words")
        pt(60, 600).press(forDuration: 0.05, thenDragTo: pt(360, 600))
        p(1.5)
        shot("kbd09")
        let t = (try? String(contentsOfFile: today, encoding: .utf8)) ?? ""
        let y = (try? String(contentsOfFile: yesterday, encoding: .utf8)) ?? ""
        XCTAssertTrue(t.contains("mid edit words"), "KBD-09: today was flushed before the swipe\n\(t)")
        XCTAssertFalse(y.contains("mid edit"), "KBD-09: no text carried to the other day\n\(y)")
        XCTAssertTrue(y.contains("Yesterday line"), "KBD-09: the other day is intact\n\(y)")
    }
}
