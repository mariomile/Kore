import XCTest

/// A note edited on two devices at once (ConflictNote.swift): one choice
/// settles every place, and Undo brings both versions back. The markers are
/// a made-up note in the CI vault.
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/KeptNotesTests
final class KeptNotesTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }
    private var path = "Conflict flow.md"
    private var file: URL { URL(fileURLWithPath: "\(vault)/\(path)") }
    private let marked = """
    # Conflict flow

    Three chapters, one per season.

    <<<<<<< this device
    The test print is on January 12, at the studio.
    =======
    The test print is on January 14. The printer called.
    >>>>>>> other device

    Ask about the winter routes.

    <<<<<<< this device
    =======
    Bring twelve copies and the tape.
    >>>>>>> other device

    """

    private func shot(_ name: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name)-\(scheme).png"))
    }

    private func fileBecomes(_ what: String, _ want: (String) -> Bool) {
        for _ in 0..<40 {
            if let text = try? String(contentsOf: file, encoding: .utf8), want(text) { return }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTFail(what)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: file) }

    /// Opens the made-up note at `path`, with more launch `arguments`: it asks
    /// which version to keep.
    private func openMarked(_ arguments: [String] = []) throws -> XCUIElement {
        continueAfterFailure = false
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try marked.write(to: file, atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", scheme] + arguments
        app.launch()
        app.open(URL(string: "korenative://open?path=" + path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!)!)
        let second = app.buttons["conflict-keep-theirs"].firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 10), "the note asks which version to keep")
        return second
    }

    func testOneChoiceSettlesEveryPlaceAndUndoBringsThemBack() throws {
        let second = try openMarked(["-KoreNoticeStay", "60"])
        Thread.sleep(forTimeInterval: 0.6)
        shot("conflict")
        second.tap()
        fileBecomes("the second version is in the file, without markers") { !$0.contains("<<<<<<<") && $0.contains("January 14") && !$0.contains("January 12") }
        XCTAssertTrue(second.waitForNonExistence(timeout: 5), "the note is open to write again")
        shot("conflict-kept")
        app.buttons["Undo"].firstMatch.tap()
        fileBecomes("Undo puts both versions back") { [marked] in $0 == marked }
        XCTAssertTrue(second.waitForExistence(timeout: 5), "and asks again")
    }

    func testUndoKeepsWhatWasWrittenSince() throws {
        let second = try openMarked(["-KoreNoticeStay", "60"])
        second.tap()
        XCTAssertTrue(second.waitForNonExistence(timeout: 5), "the note is open to write again")
        app.textViews.firstMatch.tapMiddle()
        app.typeText("Qz")
        app.buttons["Undo"].firstMatch.tap()
        fileBecomes("both versions are back once, with the new words") {
            $0.components(separatedBy: "# Conflict flow").count == 2 && $0.contains("January 12") && $0.contains("January 14") && $0.contains("Qz")
        }
    }

    func testADayAsksToo() throws {
        path = "daily/2024-02-29.md"
        let second = try openMarked()
        shot("conflict-day")
        second.tap()
        fileBecomes("the second version is in the day’s file") { !$0.contains("<<<<<<<") && $0.contains("January 14") }
        // The notice outlives the page that asked, then goes by itself.
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 3), "the choice can be undone")
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(undo.exists, "two seconds later too")
        XCTAssertTrue(undo.waitForNonExistence(timeout: 8), "and the notice goes by itself")
    }
}
