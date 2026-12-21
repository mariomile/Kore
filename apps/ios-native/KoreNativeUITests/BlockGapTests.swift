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

    func testReturnAtTheCardsEndStartsTheNextItem() {
        // The note's end is the card's words' end: a tap on the empty page
        // under the card puts the caret there (the simulator's soft
        // keyboard takes no Cmd-Down).
        tap(200, firstRow + 270)
        shot("gaps-caret-under-card")
        app.typeText("\n")
        p(0.8)
        shot("gaps-return-under-card")
        XCTAssertTrue(waitForFile { $0.hasSuffix("cares.\n- ") }, "the next item, not a new quote line: \(file.debugDescription)")
        app.typeText("Next link")
        XCTAssertTrue(waitForFile { $0.hasSuffix("cares.\n- Next link") }, file.debugDescription)
        shot("gaps-after-card")
    }
}
