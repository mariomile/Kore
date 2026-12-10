import XCTest

/// Signature interaction 2 (bench/spec/signature-2026-12-09/sig-2.png):
/// hold a word while reading, a lens lists the notes it could mean, slide
/// onto one and let go: the word is a link. Run on the CI vault
/// (ci/make-vault.py), whose today's daily note reads "Send the Atlas brief
/// to the team" and which has a Projects/Project Atlas note.
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/HoldLinkTests
final class HoldLinkTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private var todayPath: String {
        let day = Date.ISO8601FormatStyle(dateSeparator: .dash, timeZone: .current).year().month().day().format(.now)
        return "\(vault)/daily/\(day).md"
    }

    private func today() -> String { (try? String(contentsOfFile: todayPath, encoding: .utf8)) ?? "" }

    private func shot(_ name: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name)-\(scheme).png"))
    }

    private func launch() -> XCUICoordinate {
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", scheme]
        app.launch()
        XCTAssertTrue(app.staticTexts["Morning"].firstMatch.waitForExistence(timeout: 10) || app.textViews.firstMatch.waitForExistence(timeout: 10))
        p(1.5)
        return app.coordinate(withNormalizedOffset: .zero)
    }

    func testSlideOntoANoteLinksTheWord() {
        continueAfterFailure = false
        XCTAssertTrue(today().contains("- [ ] Send the Atlas brief to the team"))
        let origin = launch()
        let word = origin.withOffset(CGVector(dx: Double(env["KORE_ATLAS_X"] ?? "") ?? 127, dy: Double(env["KORE_ATLAS_Y"] ?? "") ?? 322))

        // Hold, look at the lens, then slide onto its first note.
        let lens = app.otherElements["hold-link-lens"].firstMatch
        let row = app.otherElements["Link to Project Atlas"].firstMatch
        word.press(forDuration: 0.6)
        XCTAssertTrue(lens.waitForExistence(timeout: 2), "the lens opens on a held word")
        XCTAssertTrue(app.buttons["Link to Project Atlas"].firstMatch.exists || row.exists, "it offers Project Atlas")
        shot("hold-link-lens")
        app.buttons["Link to Project Atlas"].firstMatch.tap()
        p(1.5)
        XCTAssertTrue(today().contains("- [ ] Send the [[Project Atlas|Atlas]] brief to the team"), "the word became a link: \(today())")
        XCTAssertFalse(lens.exists, "the lens closed")
        shot("hold-link-linked")
    }

    func testOneGestureHoldSlideRelease() {
        continueAfterFailure = false
        let origin = launch()
        let word = origin.withOffset(CGVector(dx: Double(env["KORE_ATLAS_X"] ?? "") ?? 127, dy: Double(env["KORE_ATLAS_Y"] ?? "") ?? 322))
        // The lens's first row sits about 100 pt under the word.
        let first = origin.withOffset(CGVector(dx: 200, dy: (Double(env["KORE_ATLAS_Y"] ?? "") ?? 322) + (Double(env["KORE_ROW_DY"] ?? "") ?? 104)))
        word.press(forDuration: 0.6, thenDragTo: first, withVelocity: .slow, thenHoldForDuration: 0.4)
        p(1.5)
        XCTAssertTrue(today().contains("[[Project Atlas|Atlas]]"), "hold, slide, let go links the word: \(today())")
    }

    func testHoldAndCarryUpStillMovesTheBlock() {
        continueAfterFailure = false
        let origin = launch()
        let word = origin.withOffset(CGVector(dx: 150, dy: Double(env["KORE_DENTIST_Y"] ?? "") ?? 353))
        let above = origin.withOffset(CGVector(dx: 150, dy: 250))
        word.press(forDuration: 0.6, thenDragTo: above, withVelocity: .slow, thenHoldForDuration: 0.4)
        p(1.5)
        let text = today()
        guard let dentist = text.range(of: "Book the dentist"), let coffee = text.range(of: "Coffee with") else { return XCTFail(text) }
        XCTAssertTrue(dentist.lowerBound < coffee.lowerBound, "heading away from the lens carried the block up: \(text)")
        XCTAssertFalse(text.contains("[["  + "Book"), "nothing was linked")
    }

    func testSlideAlongTheLineTakesInMoreWords() {
        continueAfterFailure = false
        let origin = launch()
        let y = Double(env["KORE_ATLAS_Y"] ?? "") ?? 322
        let word = origin.withOffset(CGVector(dx: 127, dy: y))
        let brief = origin.withOffset(CGVector(dx: 175, dy: y))
        word.press(forDuration: 0.6, thenDragTo: brief, withVelocity: .slow, thenHoldForDuration: 0.3)
        let create = app.buttons["New note Atlas brief"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 2), "sliding right took in \"brief\"")
        create.tap()
        p(1.5)
        XCTAssertTrue(today().contains("Send the [[Atlas brief]] to the team"), "the two words link a new note: \(today())")
        XCTAssertTrue(FileManager.default.fileExists(atPath: "\(vault)/notes/atlas-brief.md"), "the note exists where Kore makes linked notes")
    }
}
