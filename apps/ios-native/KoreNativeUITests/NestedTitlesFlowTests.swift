import XCTest

/// Titles, words and quotes picked together go under the bullet above them
/// and come out again, all still picked; a bullet that holds them can be a
/// title itself. The vault needs nothing: the tests write `Titles.md`.
final class NestedTitlesFlowTests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var path: String { (env["KORE_VAULT"] ?? "") + "/Titles.md" }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }
    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private static let parts = ["## Before you leave", "Two bags and a map.", "### 1. Boots", "> Waxed the night before.", "### 2. Tickets", "> Two for the train."]
    private static func note(plan: String = "- Weekend plan", indent: String = "") -> String {
        "# Titles\n\n\(plan)\n\n" + parts.map { indent + $0 }.joined(separator: "\n\n")
    }

    /// The first body line, under the title (BlockTests' row 1).
    private var firstRow: CGFloat { CGFloat(Double(env["KORE_ROW_1"] ?? "") ?? 197) }
    private var file: String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }

    private func expect(_ wanted: String, _ message: String, line: UInt = #line) {
        for _ in 0..<30 where file.trimmingCharacters(in: .newlines) != wanted { p(0.3) }
        // On one line, so that a run's log holds all of it.
        XCTAssertEqual(file.trimmingCharacters(in: .newlines).debugDescription, wanted.debugDescription, message, line: line)
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/titles-\(tag)-\(scheme).png"))
    }

    private func tap(_ name: String) {
        let button = app.buttons[name].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 4), "\(name) is there")
        button.tap()
        p(1)
    }

    /// A tap on the block that says `words`, with others picked.
    private func pick(_ words: String) {
        let mark = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'block-mark' AND label CONTAINS %@", words)).firstMatch
        XCTAssertTrue(mark.waitForExistence(timeout: 4), "\(words) has its circle")
        mark.tap()
        p(0.3)
    }

    func testTitlesGoUnderTheBulletAboveAndComeOutAgain() {
        continueAfterFailure = false
        try? Self.note().write(toFile: path, atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", scheme]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10))
        p(1.2)
        app.open(URL(string: "korenative://open?path=Titles.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS 'Weekend plan'")).firstMatch.waitForExistence(timeout: 8), "the note opens")
        p(1.5)
        shot("0-before")

        let page = app.coordinate(withNormalizedOffset: .zero)
        page.withOffset(CGVector(dx: 300, dy: firstRow)).press(forDuration: 0.02, thenDragTo: page.withOffset(CGVector(dx: 150, dy: firstRow)), withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(app.buttons["Turn into"].firstMatch.waitForExistence(timeout: 4), "the swipe selects the bullet")
        for part in Self.parts { pick(part.trimmingCharacters(in: CharacterSet(charactersIn: "#> "))) }
        pick("Weekend plan")
        shot("1-picked")
        tap("block-more")
        tap("Indent")
        expect(Self.note(indent: "  "), "all of it goes under the bullet")
        shot("2-in")
        tap("Outdent")
        expect(Self.note(), "and comes out")
        tap("Indent")
        expect(Self.note(indent: "  "), "still picked, it goes back in")
        page.withOffset(CGVector(dx: 200, dy: 120)).tap()
        p(1)
        let done = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Done, '")).firstMatch
        if done.exists { done.tap() }
        p(1)
        shot("3-inside")

        page.withOffset(CGVector(dx: 380, dy: firstRow)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15), "a tap beside the words brings the keyboard")
        app.typeKey("2", modifierFlags: .command)
        expect(Self.note(plan: "- ## Weekend plan", indent: "  "), "the bullet is a title now and keeps what it holds")
        shot("4-title")
    }
}
