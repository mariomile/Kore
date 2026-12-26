import XCTest

/// The editor against Tauri's (the spec): slash menu, `[[` and `#` pickers,
/// pasting a link over words, and Undo after the editor's own edits. Each test
/// types on a fresh note and reads the file: the Markdown must be what Tauri
/// writes, and a sentinel typed afterwards shows where the caret was left.
/// Vault: any synthetic vault (bench/make-scroll-vault.py works); the tests
/// write `Parity *.md` at its root.
///
///     KORE_VAULT=<vault> xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/EditorParityTests
final class EditorParityTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var note: String { "Parity \(name.split(separator: " ").last?.dropLast() ?? "x").md" }

    override func setUp() {
        continueAfterFailure = false
        try? FileManager.default.createDirectory(atPath: vault + "/Projects", withIntermediateDirectories: true)
        try? "# Area Notes\n".write(toFile: vault + "/Area Notes.md", atomically: true, encoding: .utf8)
        try? "# Tagged\n\n#domain/places\n".write(toFile: vault + "/Tagged.md", atomically: true, encoding: .utf8)
        try? "# Parity\n\n".write(toFile: vault + "/" + note, atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17",
                               "-editor.defaultBullet", "NO", "-editor.bulletAfterHeading", "NO"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        Thread.sleep(forTimeInterval: 1.5)
        let encoded = note.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? note
        app.open(URL(string: "korenative://open?path=\(encoded)")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        Thread.sleep(forTimeInterval: 2)
        // The caret on the empty line under the title.
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        Thread.sleep(forTimeInterval: 0.8)
    }

    private var editor: XCUIElement {
        app.textViews.allElementsBoundByIndex.first { $0.frame.width > 0 && (($0.value as? String)?.contains("Parity") ?? false) } ?? app.textViews.firstMatch
    }

    private func body() -> String {
        let text = (try? String(contentsOfFile: vault + "/" + note, encoding: .utf8)) ?? ""
        return text.replacingOccurrences(of: "# Parity\n", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The file's body once it has saved (800 ms after the last change).
    private func expect(_ wanted: String, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<20 where body() != wanted { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertEqual(body(), wanted, message, file: file, line: line)
    }

    /// What the note reads on screen under its title. The file is no measure
    /// of Undo: it leaves out what the save does, an empty last item or box.
    private func expectOnScreen(_ wanted: String, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        var shown: String { (editor.value as? String ?? "").replacingOccurrences(of: "# Parity\n", with: "").trimmingCharacters(in: .newlines) }
        for _ in 0..<20 where shown != wanted { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertEqual(shown, wanted, message, file: file, line: line)
    }

    private func type(_ text: String) {
        app.typeText(text)
        Thread.sleep(forTimeInterval: 0.4)
    }

    private func undo() {
        app.typeKey("z", modifierFlags: .command)
        Thread.sleep(forTimeInterval: 0.5)
    }

    /// Undo by shaking. After a pick by finger, a key XCTest presses can get
    /// lost before it reaches the app; on a phone nobody presses one there.
    private func undoByShaking(file: StaticString = #filePath, line: UInt = #line) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName("com.apple.UIKit.SimulatorShake" as CFString), nil, nil, true)
        let undo = app.alerts.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "a shake offers Undo", file: file, line: line)
        undo.tap()
        Thread.sleep(forTimeInterval: 0.5)
    }

    // MARK: Pills

    /// A tag's pill and a date's chip add room around their text: typing
    /// past them keeps every character and the caret where it was typed.
    func testTypingPastATagPillAndADateChip() {
        type("Moved to Friday #atlas ")
        type("then 2026-12-10 ok\n- [ ] Call the printer #print")
        type(" now")
        expect("Moved to Friday #atlas then 2026-12-10 ok\n- [ ] Call the printer #print now", "pills and chips never eat or move typed text")
    }

    // MARK: Slash menu

    func testSlashHeadingThenTyping() {
        type("/head")
        let item = app.descendants(matching: .any)["slash.heading2"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 2), "the slash menu opens and narrows")
        item.tap()
        type("Plan")
        expect("## Plan", "Heading 2 replaces the /query; the caret waits after `## `")
    }

    func testSlashToDo() {
        type("/todo")
        app.descendants(matching: .any)["slash.todo"].firstMatch.tap()
        type("Buy milk")
        expect("- [ ] Buy milk", "To-do writes `- [ ] ` and the caret follows it")
    }

    func testEscapeClosesTheSlashMenu() {
        type("/todo")
        let item = app.descendants(matching: .any)["slash.todo"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 2), "the slash menu opens")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(item.waitForNonExistence(timeout: 2), "Escape closes it")
        type(" list")
        expect("/todo list", "what was typed stays, and typing goes on after it")
    }

    // MARK: Pickers

    func testWikiLinkPicker() {
        type("See [[Area")
        let pick = app.buttons["Link to Area Notes"].firstMatch
        XCTAssertTrue(pick.waitForExistence(timeout: 3), "the [[ picker offers the note")
        pick.tap()
        Thread.sleep(forTimeInterval: 0.4)
        type(" ok")
        expect("See [[Area Notes]] ok", "the link closes and the caret lands after `]]`")
    }

    func testTagPicker() {
        type("Filed #dom")
        let pick = app.buttons["Tag domain/places"].firstMatch
        XCTAssertTrue(pick.waitForExistence(timeout: 3), "the # picker offers the tag")
        pick.tap()
        Thread.sleep(forTimeInterval: 0.4)
        type("ok")
        expect("Filed #domain/places ok", "the tag completes with a space and the caret after it")
    }

    // MARK: Paste

    func testPasteLinkOverWords() {
        type("Read Kore")
        // Select the word just typed.
        app.typeKey(.leftArrow, modifierFlags: [.shift, .option])
        Thread.sleep(forTimeInterval: 0.3)
        UIPasteboard.general.string = "https://kore.app/docs"
        app.typeKey("v", modifierFlags: .command)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Paste"].firstMatch
        if allow.waitForExistence(timeout: 1.5) { allow.tap() }
        Thread.sleep(forTimeInterval: 0.5)
        type("!")
        expect("Read [Kore](https://kore.app/docs)!", "a URL pasted over words links them; the caret ends after the link")
    }

    // MARK: Undo

    func testUndoAfterListReturn() {
        type("- one\n")
        type("two")
        expect("- one\n- two", "Return carries the list on")
        undo()
        expectOnScreen("- one\n- ", "Undo takes back the typing first")
        undo()
        expectOnScreen("- one", "then the list item Return started, with no stray text")
        type(" more")
        expect("- one more", "the caret is back at the end of the first item")
    }

    func testUndoSlashCommand() {
        type("/todo")
        app.descendants(matching: .any)["slash.todo"].firstMatch.tap()
        expectOnScreen("- [ ] ", "the pick puts an empty to-do")
        undoByShaking()
        expect("/todo", "Undo turns the to-do back into what was typed")
    }

    func testUndoPickedLink() {
        type("See [[Area")
        app.buttons["Link to Area Notes"].firstMatch.tap()
        expectOnScreen("See [[Area Notes]]", "the pick closes the link")
        undoByShaking()
        expectOnScreen("See [[Area", "Undo takes the picked link back to the query")
        expect("See [[Area", "and the file follows")
    }
}
