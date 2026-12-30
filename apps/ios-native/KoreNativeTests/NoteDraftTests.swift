import XCTest
@testable import Kore_Native

/// A new note has no file until something is written in it (`NoteDraft`).
final class NoteDraftTests: XCTestCase {
    private var vault: TestVault!
    override func setUpWithError() throws { vault = try TestVault() }
    override func tearDown() { vault.remove() }

    private func files() -> [String] {
        let found = FileManager.default.enumerator(atPath: vault.root.path)?.compactMap { $0 as? String } ?? []
        return found.filter { $0.hasSuffix(".md") }.sorted()
    }

    @MainActor func testAnUntouchedNoteLeavesNoFile() {
        let store = VaultStore(vault: vault.vault, id: UUID().uuidString)
        let note = store.newDraft(in: "Projects")
        XCTAssertEqual(note.path, "Projects/Untitled.md")
        XCTAssertEqual(store.drafts[note.path]?.text, "# ")
        XCTAssertEqual(files(), [])
        XCTAssertFalse(store.notes.contains { $0.path == note.path })
        store.dropDraft(note.path)
        XCTAssertEqual(store.newDraft(in: "Projects").path, "Projects/Untitled.md")
    }

    @MainActor func testTheFirstSaveMakesTheFile() throws {
        let store = VaultStore(vault: vault.vault, id: UUID().uuidString)
        let note = store.newDraft(in: "Projects")
        _ = try vault.vault.saveEdit("# Trip\n", to: note.path, base: "")
        store.draftLanded(note.path)
        store.didSave(path: note.path, text: "# Trip\n")
        XCTAssertEqual(files(), ["Projects/Untitled.md"])
        XCTAssertNil(store.drafts[note.path])
        XCTAssertNotNil(store.opens[note.path])
        XCTAssertEqual(store.notes.first?.title, "Trip")
    }

    @MainActor func testTwoNewNotesNeverShareAName() throws {
        try vault.write("Untitled.md", "# \n")
        let store = VaultStore(vault: vault.vault, id: UUID().uuidString)
        XCTAssertEqual(store.newDraft().path, "Untitled 2.md")
        XCTAssertEqual(store.newDraft().path, "Untitled 3.md")
    }

    /// A file that lands at the draft's name from elsewhere is another note:
    /// the draft keeps its page and goes on under the next name.
    @MainActor func testAFileFromElsewhereNeverEndsTheDraft() throws {
        let store = VaultStore(vault: vault.vault, id: UUID().uuidString)
        let note = store.newDraft(in: "Projects")
        try vault.write("Projects/Untitled.md", "# From the Mac\n")
        store.didSave(path: note.path, text: "# From the Mac\n")
        XCTAssertNotNil(store.drafts[note.path])
        XCTAssertTrue(store.renameDraft(note.path))
        XCTAssertEqual(store.draftPaths, ["Projects/Untitled 2.md"])
        XCTAssertFalse(store.renameDraft(note.path), "no draft is left there")
    }

    /// A note made at once, as a table's row, keeps clear of the drafts.
    @MainActor func testANoteWithAFileNeverTakesADraftsName() throws {
        let store = VaultStore(vault: vault.vault, id: UUID().uuidString)
        let draft = store.newDraft(in: "Projects")
        XCTAssertEqual(store.newNote(in: "Projects")?.path, "Projects/Untitled 2.md")
        XCTAssertNotNil(store.drafts[draft.path])
    }

    /// A folder picked while the first save runs moves the file it made.
    @MainActor func testAFolderPickedDuringTheFirstSaveMovesTheFile() async throws {
        let store = VaultStore(vault: vault.vault, id: UUID().uuidString)
        let note = store.newDraft(), file = vault.vault.url(for: note.path)
        NoteWrites.shared.began(file)
        let moving = Task { try await store.moveDraft(note.path, to: "Areas") }
        await Task.yield()
        XCTAssertNotNil(store.drafts[note.path], "it waits for the save")
        _ = try vault.vault.saveEdit("# Trip\n", to: note.path, base: "")
        store.draftLanded(note.path)
        store.didSave(path: note.path, text: "# Trip\n")
        NoteWrites.shared.ended(file, landed: true)
        try await moving.value
        XCTAssertEqual(files().count, 1)
        XCTAssertTrue(try XCTUnwrap(files().first).hasPrefix("Areas/"))
    }

    @MainActor func testAnotherFolderTakesTheDraftAndItsPage() async throws {
        let store = VaultStore(vault: vault.vault, id: UUID().uuidString)
        let note = store.newDraft(), since = store.fileMoves.count
        try await store.moveDraft(note.path, to: "Areas")
        XCTAssertEqual(Array(store.drafts.keys), ["Areas/Untitled.md"])
        XCTAssertEqual(store.drafts["Areas/Untitled.md"]?.folder, "Areas")
        for _ in 0..<100 where store.fileMoves.count == since { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(store.place(of: note.path, since: since), "Areas/Untitled.md")
        XCTAssertEqual(files(), [])
    }

    @MainActor func testAFolderThatIsATypesHomeGivesItsType() async throws {
        try vault.write("tags/book.md", "---\nkore: tag\nfolder: Library/{title}\n---\n# Book\n")
        let store = VaultStore(vault: vault.vault, id: UUID().uuidString)
        await store.reloadTypes()
        let type = try XCTUnwrap(store.types.first)
        let homed = store.newDraft(in: "Library")
        XCTAssertEqual(homed.path, "Library/Untitled/Untitled.md")
        XCTAssertTrue(try XCTUnwrap(store.drafts[homed.path]).text.contains(type.tag))
        // Moved out of it, the note is a plain one again.
        try await store.moveDraft(homed.path, to: "Areas")
        XCTAssertEqual(store.drafts["Areas/Untitled.md"]?.text, "# ")
        // One made as a Book stays a Book, and two never share a folder.
        let made = store.newDraft(of: type)
        XCTAssertEqual(made.path, "Library/Untitled/Untitled.md")
        XCTAssertEqual(store.newDraft(of: type).path, "Library/Untitled 2/Untitled 2.md")
        try await store.moveDraft(made.path, to: "")
        XCTAssertTrue(try XCTUnwrap(store.drafts["Untitled.md"]).text.contains(type.tag))
    }
}
