import XCTest

/// Linking a held word (signature interaction 2, bench/spec/
/// signature-2026-12-09/sig-2.png; Mario 2026-12-21): hold a word while
/// reading, the block's menu opens with the word's link on top, and that row
/// opens the lens of the notes it could mean. Runs on the CI vault
/// (ci/make-vault.py), which has a Projects/Project Atlas note.
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/HoldLinkTests
final class HoldLinkTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var note: String { vault + "/Hold a word.md" }
    /// The note's first line, laid out as GesturesTests' Blocks.md.
    private var line: CGFloat { CGFloat(Double(env["KORE_ROW_1"] ?? "") ?? 197) }

    override func setUp() {
        continueAfterFailure = false
        try? "# Hold a word\n\nAtlas brief for the team\nBook the dentist\n".write(toFile: note, atomically: true, encoding: .utf8)
        let made = [note, vault + "/notes/atlas-brief.md"]
        addTeardownBlock {
            for path in made { try? FileManager.default.removeItem(atPath: path) }
        }
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        app.open(URL(string: "korenative://open?path=Hold%20a%20word.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        Thread.sleep(forTimeInterval: 1.8)
    }

    private func read() -> String { (try? String(contentsOfFile: note, encoding: .utf8)) ?? "" }

    private func waitFor(_ words: String) -> Bool {
        for _ in 0..<20 where !read().contains(words) { Thread.sleep(forTimeInterval: 0.3) }
        return read().contains(words)
    }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private func shot(_ name: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    /// Holds "Atlas", the first word, and opens the lens from the menu.
    private func openLens() -> XCUIElement {
        pt(36, line).press(forDuration: 1.0)
        let link = app.buttons["block-menu-Link word"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 3), "the held word's link is in the block's menu")
        XCTAssertEqual(link.label, "Link \u{201C}Atlas\u{201D}")
        XCTAssertLessThan(link.frame.maxY, app.buttons["Move up"].firstMatch.frame.minY + 1, "it is the first row")
        Thread.sleep(forTimeInterval: 0.5)
        shot("hold-link-menu")
        link.tap()
        let lens = app.otherElements["hold-link-lens"].firstMatch
        XCTAssertTrue(lens.waitForExistence(timeout: 2), "the row opens the lens")
        XCTAssertTrue(app.descendants(matching: .any)["block-hold-menu"].firstMatch.waitForNonExistence(timeout: 2), "the menu made way")
        return lens
    }

    func testTheMenusLinkRowLinksTheHeldWord() {
        let lens = openLens()
        let row = app.buttons["Link to Project Atlas"].firstMatch
        XCTAssertTrue(row.exists, "it offers Project Atlas")
        Thread.sleep(forTimeInterval: 0.5)
        shot("hold-link-lens")
        row.tap()
        XCTAssertTrue(waitFor("[[Project Atlas|Atlas]] brief for the team"), "the word became a link: \(read())")
        XCTAssertTrue(lens.waitForNonExistence(timeout: 2), "the lens closed")
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 3), "nothing stays selected")
        shot("hold-link-linked")
    }

    func testSlideAlongTheLineTakesInMoreWords() {
        _ = openLens()
        pt(36, line).press(forDuration: 0.05, thenDragTo: pt(84, line), withVelocity: .slow, thenHoldForDuration: 0.2)
        let create = app.buttons["New note Atlas brief"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 2), "sliding right took in \"brief\"")
        shot("hold-link-two-words")
        create.tap()
        XCTAssertTrue(waitFor("[[Atlas brief]] for the team"), "the two words link a new note: \(read())")
        XCTAssertTrue(FileManager.default.fileExists(atPath: "\(vault)/notes/atlas-brief.md"), "the note exists where Kore makes linked notes")
    }
}
