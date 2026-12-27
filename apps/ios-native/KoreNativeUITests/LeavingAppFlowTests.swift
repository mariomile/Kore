import XCTest

/// Kore left with the Home gesture while writing in a long day, and opened
/// again: the page stays where it was read, whatever is selected and wherever
/// the caret stands.
///
///     TEST_RUNNER_KORE_VAULT=<vault> xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/LeavingAppFlowTests
final class LeavingAppFlowTests: XCTestCase {
    override func invokeTest() {
        for _ in 1...8 { super.invokeTest() }
    }

    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }
    private var moves: String { vault + ".scroll.txt" }
    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private static let day = (1...60).map { part in
        "Paragraph \(part): the day goes on, with a line long enough to wrap on a phone and keep the page tall.\n\n- item \(part)\n"
    }.joined(separator: "\n") + "\nThe last words of the day.\n"

    private func pt(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    override func setUp() {
        continueAfterFailure = false
        try? Self.day.write(toFile: "\(vault)/daily/\(Date.now.localDay).md", atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", scheme, "-editor.smoothCaret", "YES",
                               "-KoreScrollProbe", "YES", "-KoreScrollProbeFile", moves]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10))
        p(2.5)
        pt(200, 268).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the tap brings the keyboard")
        p(1)
    }

    func testEverythingSelectedKeepsThePage() {
        // From the text's own menu, as a finger does it: with ⌘A the keyboard
        // on screen takes itself for a hardware one's.
        let all = app.menuItems["Select All"].firstMatch
        for _ in 0..<3 where !all.exists {
            pt(200, 268).tap()
            _ = all.waitForExistence(timeout: 2)
        }
        if all.exists { all.tap() } else { app.typeKey("a", modifierFlags: .command) }
        p(1)
        let place = { self.app.descendants(matching: .any)["editor-selection"].firstMatch.frame.minY }
        assertStays("everything selected, at the top", place)
        drag(from: low, to: 220)
        drag(from: low, to: 220)
        assertStays("everything selected, further down", place)
    }

    func testTheCaretAboveThePageKeepsThePage() {
        drag(from: low, to: 220)
        drag(from: low, to: 220)
        assertStays("the caret above the page", caret)
        assertTypingShowsTheCaret()
    }

    func testTheCaretBelowThePageKeepsThePage() {
        for _ in 0..<3 { drag(from: low, to: 220) }
        pt(200, 330).tap()
        p(1)
        assertStays("the caret on the page", caret)
        for _ in 0..<2 { drag(from: 220, to: low) }
        assertStays("the caret below the page", caret)
        assertTypingShowsTheCaret()
    }

    // MARK: Steps

    private var low: CGFloat { app.keyboards.firstMatch.frame.minY - 100 }

    private func drag(from: CGFloat, to: CGFloat) {
        pt(330, from).press(forDuration: 0.02, thenDragTo: pt(330, to), withVelocity: .fast, thenHoldForDuration: 0)
        p(1)
    }

    /// Down the screen, where the caret stands on today's page, also past its edges.
    private func caret() -> CGFloat {
        let width = app.frame.width
        let carets = app.otherElements.matching(identifier: "editor-caret").allElementsBoundByIndex.map(\.frame)
        return carets.first { $0.minX >= 0 && $0.maxX <= width }?.minY ?? .nan
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let name = tag.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: " ", with: "-")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/leaving-\(name)-\(scheme).png"))
    }

    private func assertStays(_ step: String, _ place: () -> CGFloat) {
        let before = place()
        XCTAssertFalse(before.isNaN, "\(step): its place can be read")
        shot("\(step) before")
        let logged = lines().count
        XCUIDevice.shared.press(.home)
        p(3)
        app.activate()
        let keyboard = app.keyboards.firstMatch
        if !keyboard.waitForExistence(timeout: 5) {
            // Late on a slow Mac, or gone: the picture and the lines tell.
            shot("\(step) no keyboard")
            let isLate = keyboard.waitForExistence(timeout: 20)
            print("\(step): the keyboard is \(isLate ? "back late" : "gone")")
            XCTAssertTrue(isLate, "\(step): the keyboard is back\n" + lines().dropFirst(logged).joined(separator: "\n"))
        }
        p(2)
        shot("\(step) after")
        XCTAssertEqual(place(), before, accuracy: 2, "\(step): the page stays\n" + lines().dropFirst(logged).joined(separator: "\n"))
    }

    /// Back in front, the page goes to the caret again as soon as it is needed.
    private func assertTypingShowsTheCaret() {
        let hidden = caret()
        XCTAssertFalse((60...low + 100).contains(hidden), "the caret is off the page (\(hidden))")
        let logged = lines().count
        app.typeText("x")
        p(1)
        shot("typed after")
        let shown = caret()
        XCTAssertTrue((60...low + 100).contains(shown), "a key brings the caret back on the page (\(shown))\n" + lines().dropFirst(logged).joined(separator: "\n"))
    }

    private func lines() -> [String] {
        ((try? String(contentsOfFile: moves, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }
}
