import XCTest

/// A long day selected whole with the text's own menu, scrolled down and back,
/// then indented: every block stays selected, and every item of the file moves.
///
///     python3 apps/ios-native/ci/make-vault.py <vault>
///     TEST_RUNNER_KORE_VAULT=<vault> TEST_RUNNER_KORE_SHOTS=<dir> xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/LongSelectionFlowTests
final class LongSelectionFlowTests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }
    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private static let day = "Morning notes for the day.\n\n" + (1...40).map { part in
        "Paragraph \(part): the day goes on, with a line long enough to wrap on a phone and keep the page tall.\n\n"
            + "- item \(part)\n  - under item \(part)\n- [ ] task \(part)\n"
    }.joined(separator: "\n") + "\nThe last words of the day.\n"

    /// Three in each part, the first words and the last.
    private static let blocks = 40 * 3 + 2

    private static let indented = day.replacingOccurrences(of: #"(?m)^(?= *- )"#, with: "  ", options: .regularExpression)

    private var file: String {
        let day = Date.ISO8601FormatStyle(dateSeparator: .dash, timeZone: .current).year().month().day().format(.now)
        return "\(vault)/daily/\(day).md"
    }
    private var text: String { (try? String(contentsOfFile: file, encoding: .utf8)) ?? "" }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/long-selection-\(tag)-\(scheme).png"))
    }

    override func setUp() {
        continueAfterFailure = false
        try? Self.day.write(toFile: file, atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", scheme, "-editor.smoothCaret", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10))
        p(2.5)
    }

    /// A tap puts the caret, a second one there opens the menu: Select All.
    private func selectEverything() {
        pt(200, 268).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the tap brings the keyboard")
        p(1)
        let all = app.menuItems["Select All"].firstMatch
        for _ in 0..<3 where !all.exists {
            pt(200, 268).tap()
            _ = all.waitForExistence(timeout: 2)
        }
        shot("0-menu")
        // A simulator that shows no menu still has the shortcut.
        if all.exists { all.tap() } else { app.typeKey("a", modifierFlags: .command) }
        p(1)
    }

    /// How many blocks the top bar says are selected; 0 without a selection.
    private var selectedBlocks: Int {
        let count = app.staticTexts["block-selection-count"].firstMatch
        return count.exists ? Int(count.label.prefix { $0.isNumber }) ?? 0 : 0
    }

    /// Every ring on the screen is filled.
    private func assertAllSelected(_ step: String) {
        XCTAssertEqual(selectedBlocks, Self.blocks, "\(step): every block is selected")
        let rings = app.descendants(matching: .any).matching(identifier: "block-mark").allElementsBoundByIndex.filter { $0.frame.minY > 120 && $0.frame.maxY < app.frame.maxY - 140 }
        XCTAssertGreaterThan(rings.count, 3, "\(step): the screen has blocks")
        XCTAssertEqual(rings.filter { !$0.isSelected }.map(\.label), [], "\(step): none on screen is left out")
    }

    private func waitForFile(_ expected: String) {
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, text != expected { p(0.5) }
    }

    func testEverythingSelectedStaysSelectedAndIndents() {
        selectEverything()
        shot("1-selected")
        assertAllSelected("at once")
        for step in 1...6 {
            app.swipeUp(velocity: .fast)
            p(1)
            shot("2-down-\(step)")
            assertAllSelected("down \(step)")
        }
        for step in 1...3 {
            app.swipeDown(velocity: .fast)
            p(1)
            shot("2-back-\(step)")
            assertAllSelected("back \(step)")
        }
        app.buttons["block-more"].firstMatch.tap()
        let indent = app.buttons["Indent"].firstMatch, outdent = app.buttons["Outdent"].firstMatch
        XCTAssertTrue(indent.waitForExistence(timeout: 4) && indent.isEnabled, "More offers Indent for everything")
        p(1)
        shot("3-before")
        indent.tap()
        waitForFile(Self.indented)
        shot("3-indented")
        let moved = zip(text.components(separatedBy: "\n"), Self.day.components(separatedBy: "\n")).filter { $0 == "  " + $1 }.count
        XCTAssertEqual(text, Self.indented, "\(moved) of 120 items moved")
        XCTAssertTrue(outdent.isEnabled, "and can come back")
        outdent.tap()
        waitForFile(Self.day)
        XCTAssertEqual(text, Self.day, "Outdent takes everything back")
        XCTAssertEqual(selectedBlocks, Self.blocks, "everything is still selected")
        shot("4-outdented")
    }

    /// A hardware keyboard's ⌘] and ⌘[ move selected blocks too.
    func testKeysIndentEverythingSelected() {
        selectEverything()
        assertAllSelected("at once")
        app.typeKey("]", modifierFlags: .command)
        waitForFile(Self.indented)
        XCTAssertEqual(text, Self.indented, "⌘] moves every item")
        app.typeKey("[", modifierFlags: .command)
        waitForFile(Self.day)
        XCTAssertEqual(text, Self.day, "⌘[ takes them back")
        XCTAssertEqual(selectedBlocks, Self.blocks, "everything is still selected")
    }

    // MARK: Words

    /// ⇧⌘↓ selects words, not blocks: their tint covers the screen wherever
    /// the page is.
    func testWordsSelectedToTheEndStayLit() {
        pt(200, 268).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the tap brings the keyboard")
        p(1)
        app.typeKey(.downArrow, modifierFlags: [.command, .shift])
        p(1)
        for step in 1...4 {
            app.swipeDown(velocity: .fast)
            p(1.5)
            assertLit("words-up-\(step)")
        }
        for step in 1...3 {
            app.swipeUp(velocity: .fast)
            p(1.5)
            assertLit("words-down-\(step)")
        }
    }

    /// The probe's `lit` is the tint's top and foot on the screen.
    private func assertLit(_ step: String) {
        shot(step)
        let value = app.descendants(matching: .any)["editor-selection"].firstMatch.value as? String ?? ""
        let lit = value.components(separatedBy: "lit=").last?.split(separator: ",").compactMap { Double($0) } ?? []
        XCTAssertEqual(lit.count, 2, "\(step): the tint is on the page (\(value))")
        guard lit.count == 2 else { return }
        XCTAssertLessThan(lit[0], 300, "\(step): lit from the screen's top (\(value))")
        XCTAssertGreaterThan(lit[1], 480, "\(step): down to the keyboard (\(value))")
    }
}
