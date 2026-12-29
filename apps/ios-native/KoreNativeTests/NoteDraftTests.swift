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

    @MainActor func testAnotherFolderTakesTheDraftAndItsPage() async throws {
        let store = VaultStore(vault: vault.vault, id: UUID().uuidString)
        let note = store.newDraft(), since = store.fileMoves.count
        store.moveDraft(note.path, to: "Areas")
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
        store.moveDraft(homed.path, to: "Areas")
        XCTAssertEqual(store.drafts["Areas/Untitled.md"]?.text, "# ")
        // One made as a Book stays a Book, and two never share a folder.
        let made = store.newDraft(of: type)
        XCTAssertEqual(made.path, "Library/Untitled/Untitled.md")
        XCTAssertEqual(store.newDraft(of: type).path, "Library/Untitled 2/Untitled 2.md")
        store.moveDraft(made.path, to: "")
        XCTAssertTrue(try XCTUnwrap(store.drafts["Untitled.md"]).text.contains(type.tag))
    }
}
