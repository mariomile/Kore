import XCTest

/// Two bugs of the text selection stay fixed: a word selected under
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

    /// The list: an empty item, then the item with its done tasks, and
    /// a long day after it, so the page lays out what it scrolls to.
    private static let body = "# Party\n\n- \n- party\n    - [x] paper\n    - [x] round lamps\n    - [x] garland\n    - [x] plates\n\n"
        + (1...120).map { "Paragraph \($0): the day goes on, with a line long enough to wrap on a phone and keep the page tall." }.joined(separator: "\n\n") + "\n"

    /// Today's daily page holds the list (the calendar strip
    /// and the day's title above it), or a note of its own does.
    private func launch(daily: Bool) {
        continueAfterFailure = false
        tag = daily ? "daily" : "note"
        try? FileManager.default.createDirectory(atPath: vault + "/Research", withIntermediateDirectories: true)
        try? Self.body.dropFirst(daily ? "# Party\n\n".count : 0).description.write(toFile: file, atomically: true, encoding: .utf8)
        // No calendar: a meeting of today stands between the title and the first line, where these tests tap.
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", scheme, "-editor.smoothCaret", "YES", "-kore.calendar.enabled", "NO"]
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
    private var file: String { vault + (tag == "daily" ? "/daily/\(Date.now.localDay).md" : "/Research/Selection.md") }
    private var text: String { (try? String(contentsOfFile: file, encoding: .utf8)) ?? "" }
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

    /// The caret on the empty item, then a double tap on "party" under it:
    /// the empty item folds to its own height as the caret leaves it.
    private func selectParty() {
        // The empty item's line: the caret tells where the lines are.
        pt(200, firstLine).tap()
        XCTAssertTrue(caret.waitForExistence(timeout: 3), "no caret after the tap")
        p(1)
        let line = caret.frame
        // "party", one item below wherever the tap landed.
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
            selectParty()
            p(0.8)
            assertOnItsWords("word")
            app.terminate()
        }
    }

    func testASelectionStaysOnItsWordsWhileThePageScrolls() {
        for daily in [true, false] {
            launch(daily: daily)
            selectParty()
            p(0.8)
            assertOnItsWords("before-scroll")
            scroll()
            // Typed over, the file says which words were still selected.
            app.typeText("Z")
            for _ in 0..<20 where !text.contains("Z") { p(0.25) }
            XCTAssertTrue(text.contains("- \n- Z\n    - [x] paper\n"), "\(tag): the same word is selected after the scroll:\n\(text.prefix(160))")
            app.terminate()
        }
    }

    /// How many blocks the top bar says are selected; 0 without a selection.
    private var selectedBlocks: Int {
        let count = app.staticTexts["block-selection-count"].firstMatch
        return count.exists ? Int(count.label.prefix { $0.isNumber }) ?? 0 : 0
    }

    /// On a day read with the keyboard down, a swipe left on a block selects
    /// it and the day stays; a swipe right goes to the day before, and one
    /// left on the day's title comes back.
    func testASwipeOnADaySelectsWithTheKeyboardDown() {
        launch(daily: true)
        // The first paragraph, then the one under it.
        let row: CGFloat = 478, next = row + 84
        XCTAssertFalse(app.keyboards.firstMatch.exists, "nobody is typing")
        swipe(from: 300, to: 150, y: row)
        p(1)
        shot("swiped-at-rest")
        XCTAssertEqual(selectedBlocks, 1, "the swipe selects the block")
        XCTAssertTrue(app.buttons["Turn into"].firstMatch.exists, "its bar is there")
        XCTAssertTrue(isOn(0), "the day stays")
        swipe(from: 300, to: 150, y: next)
        p(1)
        shot("swiped-twice-at-rest")
        XCTAssertEqual(selectedBlocks, 2, "a second swipe adds the block under it")
        app.buttons["Done, 2 blocks selected"].firstMatch.tap()
        p(1)
        XCTAssertEqual(selectedBlocks, 0, "Done ends it")
        flick(from: 100, to: 330, y: row)
        XCTAssertTrue(isOn(-1), "a swipe right goes back a day")
        p(1)
        flick(from: 330, to: 100, y: 200)
        XCTAssertTrue(isOn(0), "a swipe left off the text goes to the next day")
        XCTAssertEqual(selectedBlocks, 0, "and selects nothing")
    }

    /// On a day, sliding along the rings selects what it passes and the day
    /// stays; at the bar over the page's end the page scrolls on and what
    /// comes in is selected too. Beside the rings the page still scrolls.
    func testSlidingAlongTheRingsOfADaySelects() {
        launch(daily: true)
        let row: CGFloat = 478, ring = app.frame.width - 24
        swipe(from: 300, to: 150, y: row)
        p(1)
        XCTAssertEqual(selectedBlocks, 1, "the swipe selects the block")
        pt(ring, row).press(forDuration: 0.02, thenDragTo: pt(ring, row + 168), withVelocity: .slow, thenHoldForDuration: 0.1)
        p(0.8)
        shot("ring-slide")
        XCTAssertEqual(selectedBlocks, 3, "the two under it too")
        XCTAssertTrue(isOn(0), "the day stays")
        let bar = app.buttons["Turn into"].firstMatch.frame.minY
        pt(ring, row + 168).press(forDuration: 0.02, thenDragTo: pt(ring, bar - 20), withVelocity: .slow, thenHoldForDuration: 2)
        p(0.8)
        shot("ring-slide-edge")
        let picked = selectedBlocks
        XCTAssertGreaterThan(picked, 8, "the page went on under the finger")
        pt(200, 600).press(forDuration: 0.02, thenDragTo: pt(200, 300), withVelocity: .slow, thenHoldForDuration: 0.1)
        p(0.8)
        XCTAssertEqual(selectedBlocks, picked, "a drag beside the rings scrolls and selects nothing")
    }

    private func swipe(from: CGFloat, to: CGFloat, y: CGFloat) {
        pt(from, y).press(forDuration: 0.02, thenDragTo: pt(to, y), withVelocity: .slow, thenHoldForDuration: 0.1)
    }

    /// As a finger turns the day: slow, the same way stops short of the next page.
    private func flick(from: CGFloat, to: CGFloat, y: CGFloat) {
        pt(from, y).press(forDuration: 0.02, thenDragTo: pt(to, y), withVelocity: .fast, thenHoldForDuration: 0)
    }

    /// Whether the strip has the day `offset` days from today as the one shown.
    private func isOn(_ offset: Int) -> Bool {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: .now)) ?? .now
        let shown = app.buttons.matching(NSPredicate(format: "label == %@ AND isSelected == true", day.formatted(date: .complete, time: .omitted))).firstMatch
        return shown.waitForExistence(timeout: 4)
    }

    /// The swipe on a long day with the keyboard up: the block is selected,
    /// stays so once the keyboard is gone, and a tap adds another.
    func testASwipeOnALongDaySelectsWhileTyping() {
        launch(daily: true)
        pt(200, firstLine).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the tap brings the keyboard")
        p(0.8)
        let row = caret.frame.maxY + caret.frame.height * 6
        swipe(from: 300, to: 150, y: row)
        p(2)
        shot("swiped")
        XCTAssertEqual(selectedBlocks, 1, "the swipe selects the block")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "the keyboard stays down")
        pt(200, row + 90).tap()
        p(1)
        shot("swiped-and-tapped")
        XCTAssertEqual(selectedBlocks, 2, "a tap adds the block under it")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "a tap while selecting never types")
    }

    /// Slow drags with no fling in the room above the keyboard, down the
    /// page and back: the words go with the page, their tint on them.
    private func scroll() {
        let keyboard = app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame.minY : app.frame.maxY
        let low = keyboard - 100, high = max(200, keyboard - 280)
        for (index, (from, to)) in [(low, high), (low, high), (high, low)].enumerated() {
            let before = selection.frame.minY
            pt(330, from).press(forDuration: 0.05, thenDragTo: pt(330, to), withVelocity: .slow, thenHoldForDuration: 0.2)
            p(1.2)
            // A drag moves the page by its own length, less what starts it.
            XCTAssertEqual(selection.frame.minY - before, to - from, accuracy: 40, "scroll-\(index + 1): the words move with the page")
            assertOnItsWords("scroll-\(index + 1)")
        }
    }
}
