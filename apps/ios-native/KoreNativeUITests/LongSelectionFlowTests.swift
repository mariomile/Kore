import XCTest

/// A long day selected whole with the text's own menu, scrolled to its foot
/// and back, then indented: the tint stays on every line on screen, and every
/// item of the file moves.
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
        if env["KORE_OLD"] == "1" { app.launchArguments += ["-KoreWithoutSelectionCure", "YES"] }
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

    private func waitForFile(_ expected: String) {
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, text != expected { p(0.5) }
    }

    func testEverythingSelectedStaysSelectedAndIndents() {
        // Bare page, down its right edge: where only a selection's tint draws.
        let bare = edge()
        selectEverything()
        shot("1-selected")
        assertWhole(unlike: bare, "everything selected")
        let keyboard = app.keyboards.firstMatch.frame.minY
        let low = min(keyboard, app.frame.maxY) - 100
        for (name, from, to) in [("down", low, CGFloat(220)), ("back", CGFloat(220), low)] {
            for step in 1...6 {
                pt(330, from).press(forDuration: 0.02, thenDragTo: pt(330, to), withVelocity: .fast, thenHoldForDuration: 0)
                p(1)
                shot("2-\(name)-\(step)")
                assertWhole(unlike: bare, "\(name) \(step)")
            }
        }
        let indent = app.buttons["format-indent"].firstMatch
        XCTAssertTrue(indent.waitForExistence(timeout: 3) && indent.isHittable, "Indent is on the bar while everything is selected")
        indent.tap()
        waitForFile(Self.indented)
        shot("3-indented")
        let moved = zip(text.components(separatedBy: "\n"), Self.day.components(separatedBy: "\n")).filter { $0 == "  " + $1 }.count
        XCTAssertEqual(text, Self.indented, "\(moved) of 120 items moved")
        assertWhole(unlike: bare, "after Indent")
        app.buttons["format-outdent"].firstMatch.tap()
        waitForFile(Self.day)
        shot("4-outdented")
        XCTAssertEqual(text, Self.day, "Outdent takes everything back")
    }

    /// A hardware keyboard's ⌘] and ⌘[ move them too.
    func testKeysIndentEverythingSelected() {
        selectEverything()
        app.typeKey("]", modifierFlags: .command)
        waitForFile(Self.indented)
        XCTAssertEqual(text, Self.indented, "⌘] moves every item")
        app.typeKey("[", modifierFlags: .command)
        waitForFile(Self.day)
        XCTAssertEqual(text, Self.day, "⌘[ takes them back")
    }

    /// Selected from the caret to the end with ⇧⌘↓: the tint covers the screen
    /// wherever the page is, after swipes that end over the keyboard too.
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

    /// What the probe says of the selection, down the screen: the tint's top
    /// and foot, the lines it starts and ends on, the handles that show.
    private func drawn() -> (lit: [CGFloat], ends: [CGFloat], handles: [CGFloat], value: String) {
        let value = app.descendants(matching: .any)["editor-selection"].firstMatch.value as? String ?? ""
        func heights(_ key: String) -> [CGFloat] {
            let part = value.components(separatedBy: " ").first { $0.hasPrefix(key + "=") }
            return part?.dropFirst(key.count + 1).split(separator: ",").compactMap { Double($0).map { CGFloat($0) } } ?? []
        }
        return (heights("lit"), heights("ends"), heights("handles"), value)
    }

    /// Where the page's text comes out from under the day strip, and where it
    /// ends: at the bar over the keyboard.
    private static let pageTop: CGFloat = 196
    private var pageFoot: CGFloat {
        app.keyboards.firstMatch.exists ? app.buttons["format-dismiss"].firstMatch.frame.minY - 2 : app.frame.maxY - 160
    }

    private func assertLit(_ step: String) {
        shot(step)
        let (lit, ends, _, value) = drawn()
        guard lit.count == 2, ends.count == 2 else { return XCTFail("\(step): the tint is on the page (\(value))") }
        XCTAssertLessThan(lit[0], max(Self.pageTop, ends[0]), "\(step): lit from the page's top (\(value))")
        XCTAssertGreaterThan(lit[1], 480, "\(step): down to the keyboard (\(value))")
        assertHandlesAtTheEnds(step)
    }

    /// A handle on the page stands on the line the selection starts or ends on.
    private func assertHandlesAtTheEnds(_ step: String) {
        let (_, ends, handles, value) = drawn()
        for handle in handles where handle > Self.pageTop && handle < pageFoot {
            XCTAssertTrue(ends.contains { abs($0 - handle) < 20 }, "\(step): a handle at \(handle), far from both ends (\(value))")
        }
    }

    private var logged = 0
    private typealias Ink = (red: Int, green: Int, blue: Int)

    /// The page's colours down a column at its right edge, pixel by pixel,
    /// from `top` to the bar over the keyboard, but for the text's own menu.
    private func column(from top: CGFloat = 262) -> [Ink] {
        guard let image = XCUIScreen.main.screenshot().image.cgImage, let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return [] }
        let scale = CGFloat(image.width) / app.frame.width
        let menu = app.menuItems.allElementsBoundByIndex.map(\.frame).reduce(CGRect.null) { $0.union($1) }.insetBy(dx: 0, dy: -12)
        return (Int(top * scale)..<max(Int(pageFoot * scale), Int(top * scale))).filter { menu.isNull || !(menu.minY...menu.maxY).contains(CGFloat($0) / scale) }.map { row in
            let at = row * image.bytesPerRow + Int((app.frame.width - 22) * scale) * image.bitsPerPixel / 8
            return (Int(bytes[at]), Int(bytes[at + 1]), Int(bytes[at + 2]))
        }
    }

    /// The bare page's colour there: the one most rows have.
    private func edge() -> Ink {
        let rows = column()
        let counts = Dictionary(grouping: rows) { "\($0.red),\($0.green),\($0.blue)" }
        return counts.max { $0.value.count < $1.value.count }?.value.first ?? (0, 0, 0)
    }

    /// How much of the column is lit, and the bright rows between lit ones.
    private func tint(unlike bare: Ink, from top: CGFloat) -> (share: Double, seams: Int) {
        let lit = column(from: top).map { abs($0.red - bare.red) + abs($0.green - bare.green) + abs($0.blue - bare.blue) > 6 }
        guard let top = lit.firstIndex(of: true), let foot = lit.lastIndex(of: true) else { return (0, 0) }
        return (Double(lit.filter { $0 }.count) / Double(lit.count), lit[top...foot].filter { !$0 }.count)
    }

    private func assertWhole(unlike bare: Ink, _ step: String) {
        let (_, ends, _, value) = drawn()
        let log = ((try? String(contentsOfFile: vault + ".selection.txt", encoding: .utf8)) ?? "").components(separatedBy: "\n")
        print("SELECTION PROBE, \(step): \(value)\n" + log.dropFirst(logged).suffix(8).joined(separator: "\n") + "\nEND OF SELECTION PROBE")
        logged = max(0, log.count - 1)
        // From the page's top, or the selection's first line when that shows.
        let tint = tint(unlike: bare, from: max(Self.pageTop, ends.first ?? 0))
        XCTAssertGreaterThan(tint.share, 0.99, "\(step): \(Int(tint.share * 100))% of the page's edge is lit (\(value))")
        XCTAssertEqual(tint.seams, 0, "\(step): bright rows inside the tint")
        assertHandlesAtTheEnds(step)
    }
}
