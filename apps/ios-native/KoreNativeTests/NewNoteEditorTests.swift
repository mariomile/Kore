import SwiftUI
import XCTest
@testable import Kore_Native

/// What is written first in a new note reaches a file, whatever happens
/// around it: the real editor, on a note that has no file yet (`NoteDraft`).
@MainActor
final class NewNoteEditorTests: XCTestCase {
    private var vault: TestVault!
    private var store: VaultStore!
    private var window: UIWindow?
    private var view: NoteTextView!
    private var path = ""

    override func setUp() async throws {
        vault = try TestVault()
        store = VaultStore(vault: vault.vault, id: UUID().uuidString)
    }

    override func tearDown() async throws {
        leave()
        _ = await NoteWrites.shared.settled(vault.vault.url(for: path))
        vault.remove()
    }

    private var files: [String] {
        let found = FileManager.default.enumerator(atPath: vault.root.path)?.compactMap { $0 as? String } ?? []
        return found.filter { $0.hasSuffix(".md") }.sorted()
    }

    private var editor: NoteEditor.Coordinator { view.delegate as! NoteEditor.Coordinator }

    /// Opens a new note as its page does.
    private func openNewNote() throws {
        let note = store.newDraft(in: "Projects"), chrome = NoteChromeModel(), store = try XCTUnwrap(self.store)
        path = note.path
        chrome.path = note.path
        chrome.vault = store.vault
        chrome.store = store
        let page = NoteEditor(path: note.path, vault: store.vault, folder: note.folder, backlinks: [], chrome: chrome, draft: store.drafts[note.path]?.text, onSaved: { store.didSave(path: $0, text: $1) })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        let host = UIHostingController(rootView: AnyView(page))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        self.window = window
        view = try XCTUnwrap(EditorHarness.find(in: host.view))
        EditorHarness.spin(0.05)
        view.becomeFirstResponder()
    }

    /// Back, or another note opened over it: the page goes away.
    private func leave() {
        (window?.rootViewController as? UIHostingController<AnyView>)?.rootView = AnyView(EmptyView())
        window?.layoutIfNeeded()
        EditorHarness.spin(0.05)
        window?.isHidden = true
        window = nil
    }

    private func type(_ words: String) {
        for letter in words { view.insertText(String(letter)) }
    }

    private func waitForFiles(_ expected: [String], file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date.now + 5
        while files != expected, Date.now < deadline { EditorHarness.spin(0.02) }
        XCTAssertEqual(files, expected, file: file, line: line)
    }

    func testLeavingTheAppAfterTheFirstLettersSavesThem() throws {
        try openNewNote()
        type("Fe")
        XCTAssertEqual(files, [], "the save waits for a pause")
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: UIApplication.shared)
        waitForFiles(["Projects/Untitled.md"])
        XCTAssertEqual(try vault.text("Projects/Untitled.md"), "# Fe")
    }

    /// The app may be closed for good from here: there is no later save.
    func testLeavingTheAppMidWordSavesTheWord() throws {
        try openNewNote()
        view.setMarkedText("\u{304B}", selectedRange: NSRange(location: 1, length: 0))
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: UIApplication.shared)
        EditorHarness.spin(0.2)
        XCTAssertEqual(try vault.text("Projects/Untitled.md"), "# \u{304B}", "saved at once, not after the pause")
    }

    func testLeavingThePageAfterTheFirstLettersSavesThem() throws {
        try openNewNote()
        type("Fe")
        leave()
        waitForFiles(["Projects/Untitled.md"])
        XCTAssertEqual(try vault.text("Projects/Untitled.md"), "# Fe")
    }

    /// Half a word in Japanese, or a dictated one, is kept as it stands.
    func testLeavingThePageMidWordKeepsTheWord() throws {
        try openNewNote()
        view.setMarkedText("\u{304B}", selectedRange: NSRange(location: 1, length: 0))
        leave()
        waitForFiles(["Projects/Untitled.md"])
        XCTAssertEqual(try vault.text("Projects/Untitled.md"), "# \u{304B}")
    }

    /// Sync, an agent or the share sheet makes a note with the same name:
    /// theirs stays as it is, and this one takes the next name.
    func testAnotherNoteWithItsNameKeepsBoth() throws {
        try openNewNote()
        type("Mine")
        try vault.write("Projects/Untitled.md", "# Theirs\n")
        editor.flush()
        waitForFiles(["Projects/Untitled 2.md", "Projects/Untitled.md"])
        XCTAssertEqual(try vault.text("Projects/Untitled.md"), "# Theirs\n")
        XCTAssertEqual(try vault.text("Projects/Untitled 2.md"), "# Mine")
        path = "Projects/Untitled 2.md"
    }

    /// The same, with the page told of their file before anything was typed.
    func testAnotherNoteWithItsNameBeforeTheFirstLetter() throws {
        try openNewNote()
        try vault.write("Projects/Untitled.md", "# Theirs\n")
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        XCTAssertEqual(view.textStorage.string, "# ", "their words never show here")
        XCTAssertEqual(store.draftPaths, ["Projects/Untitled 2.md"])
        XCTAssertEqual(files, ["Projects/Untitled.md"])
        XCTAssertEqual(try vault.text("Projects/Untitled.md"), "# Theirs\n")
        path = "Projects/Untitled 2.md"
    }

    func testTypingAndDeletingItAllLeavesNoFile() throws {
        try openNewNote()
        type("Fe")
        view.deleteBackward()
        view.deleteBackward()
        editor.flush()
        leave()
        XCTAssertEqual(files, [])
        XCTAssertEqual(store.draftPaths, [], "its name is free again")
    }

    /// Emptied after a save, the note goes on, and so does what is typed next.
    func testDeletingItAllAfterASaveGoesOnSaving() throws {
        try openNewNote()
        type("Fe")
        editor.flush()
        waitForFiles(["Projects/Untitled.md"])
        view.deleteBackward()
        view.deleteBackward()
        type("Ferry")
        leave()
        let deadline = Date.now + 5
        while try vault.text("Projects/Untitled.md") != "# Ferry", Date.now < deadline { EditorHarness.spin(0.02) }
        XCTAssertEqual(try vault.text("Projects/Untitled.md"), "# Ferry")
        XCTAssertEqual(files.count, 1)
    }

    func testAPropertyFirstMakesTheFile() throws {
        try openNewNote()
        editor.chrome.edit { "---\nstatus: Active\n---\n" + $0 }
        editor.flush()
        waitForFiles(["Projects/Untitled.md"])
        XCTAssertTrue(try vault.text("Projects/Untitled.md").contains("status: Active"))
    }

    func testAPhotoFirstMakesTheFile() throws {
        try openNewNote()
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4)) }
        UIPasteboard.general.setData(photo, forPasteboardType: "public.png")
        XCTAssertTrue(editor.paste(in: view))
        editor.flush()
        waitForFiles(["Projects/Untitled.md"])
        XCTAssertTrue(try vault.text("Projects/Untitled.md").contains(".png"))
    }
}
