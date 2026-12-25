import XCTest

/// Device feedback 2026-12-20 (Mario's daily, dark): a word selected under
/// an empty item drew its tint and handles above the word, and a selection
/// slid down the page while it scrolled instead of staying on its words.
/// Debug and test builds expose the selection as `editor-selection`: its
/// value is where UIKit draws the tint and where the selected words are,
/// both as the first line's top-left in the text view.
///
///     python3 apps/ios-native/ci/make-vault.py <vault>
///     TEST_RUNNER_KORE_VAULT=<vault> TEST_RUNNER_KORE_SHOTS=<dir> xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/SelectionTests
final class SelectionTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }
    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    /// Mario's list: an empty item, then the item with its done tasks, and
    /// a long day after it, so the page lays out what it scrolls to.
    private static let body = "# Spesa\n\n- \n- spesa\n    - [x] sedano\n    - [x] fagioli Hatta\n    - [x] pastina\n    - [x] patate\n\n"
        + (1...120).map { "Paragraph \($0): the day goes on, with a line long enough to wrap on a phone and keep the page tall." }.joined(separator: "\n\n") + "\n"

    /// Today's daily page holds the list (Mario's case: the calendar strip
    /// and the day's title above it), or a note of its own does.
    private func launch(daily: Bool) {
        continueAfterFailure = false
        tag = daily ? "daily" : "note"
        if daily {
            let day = Date.ISO8601FormatStyle(dateSeparator: .dash, timeZone: .current).year().month().day().format(.now)
            try? Self.body.dropFirst("# Spesa\n\n".count).description.write(toFile: "\(vault)/daily/\(day).md", atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.createDirectory(atPath: vault + "/Research", withIntermediateDirectories: true)
            try? Self.body.write(toFile: vault + "/Research/Selection.md", atomically: true, encoding: .utf8)
        }
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", scheme, "-editor.smoothCaret", "YES"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        if !daily {
            app.open(URL(string: "korenative://open?path=Research/Selection.md")!)
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
            if allow.waitForExistence(timeout: 2) { allow.tap() }
        }
        p(2.5)
    }

    private var tag = "note"
    /// Where the first line under the title is tapped.
    private var firstLine: CGFloat { tag == "daily" ? 268 : 204 }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/selection-\(self.tag)-\(tag)-\(scheme).png"))
    }

    private var caret: XCUIElement { app.descendants(matching: .any)["editor-caret"].firstMatch }
    private var selection: XCUIElement { app.descendants(matching: .any)["editor-selection"].firstMatch }

    /// The tint's top-left and the words' top-left, from the probe.
    private func probe(_ step: String) -> (drawn: CGPoint?, words: CGPoint, caret: CGPoint) {
        XCTAssertTrue(selection.waitForExistence(timeout: 3), "\(step): a selection is on the page")
        let value = selection.value as? String ?? ""
        func point(_ key: String) -> CGPoint? {
            guard let part = value.components(separatedBy: " ").first(where: { $0.hasPrefix(key + "=") })?.dropFirst(key.count + 1) else { return nil }
            let xy = part.split(separator: ",").compactMap { Double($0) }
            return xy.count == 2 ? CGPoint(x: xy[0], y: xy[1]) : nil
        }
        return (point("drawn"), point("words") ?? .zero, point("caret") ?? .zero)
    }

    private func assertOnItsWords(_ step: String) {
        let (drawn, words, caret) = probe(step)
        shot(step)
        XCTAssertNotNil(drawn, "\(step): UIKit's tint was found (\(selection.value ?? ""))")
        guard let drawn else { return }
        XCTAssertEqual(drawn.y, words.y, accuracy: 1.5, "\(step): the tint sits on the selected words' line, not above or below it (\(selection.value ?? ""))")
        XCTAssertEqual(drawn.x, words.x, accuracy: 1.5, "\(step): the tint starts at the first selected letter (\(selection.value ?? ""))")
        // Where the caret stands at the start, not halfway into the hidden
        // marker's kern before it: at most a handle's bar and its clearance
        // before the caret, so the bar keeps off the letter's ink.
        XCTAssertTrue(drawn.x <= caret.x + 1 && drawn.x >= caret.x - 3, "\(step): the tint and its handle start at the caret (\(selection.value ?? ""))")
    }

    /// The caret on the empty item, then a double tap on "spesa" under it:
    /// the empty item folds to its own height as the caret leaves it.
    private func selectSpesa() {
        // The empty item's line: the caret tells where the lines are.
        pt(200, firstLine).tap()
        XCTAssertTrue(caret.waitForExistence(timeout: 3), "no caret after the tap")
        p(1)
        let line = caret.frame
        // "spesa", one item below wherever the tap landed.
        var y = line.maxY + line.height * 0.9
        for _ in 0..<3 {
            pt(72, y).doubleTap()
            p(1)
            if selection.exists { break }
            y += line.height
        }
        XCTAssertTrue(selection.waitForExistence(timeout: 3), "a word was selected under the caret's line (\(line))")
    }

    func testASelectedWordUnderAnEmptyItemDrawsOnTheWord() {
        for daily in [true, false] {
            launch(daily: daily)
            selectSpesa()
            p(0.8)
            assertOnItsWords("word")
            app.terminate()
        }
    }

    func testASelectionStaysOnItsWordsWhileThePageScrolls() {
        for daily in [true, false] {
            launch(daily: daily)
            selectSpesa()
            p(0.8)
            assertOnItsWords("before-scroll")
            scroll()
            app.terminate()
        }
    }

    /// Slow drags with no fling in the room above the keyboard, down the
    /// page and back, the selection checked after each.
    private func scroll() {
        let keyboard = app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame.minY : app.frame.maxY
        let low = keyboard - 100, high = max(200, keyboard - 280)
        for (index, (from, to)) in [(low, high), (low, high), (high, low)].enumerated() {
            pt(330, from).press(forDuration: 0.05, thenDragTo: pt(330, to), withVelocity: .slow, thenHoldForDuration: 0.2)
            p(1.2)
            assertOnItsWords("scroll-\(index + 1)")
        }
    }
}
