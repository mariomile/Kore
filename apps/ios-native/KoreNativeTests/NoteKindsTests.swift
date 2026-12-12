import XCTest
@testable import Kore_Native

/// Note counts and All notes hold `kind = note` only, as Tauri's index:
/// no daily notes, templates or tag definitions; one note reads "1 note".
final class NoteKindsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("note-kinds-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ path: String, _ text: String = "# x\n") throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func testListHoldsOnlyNotes() throws {
        try write("daily/2026-12-12.md")
        try write("templates/Meeting.md")
        try write("tags/project.md", "---\nkore: tag\n---\n# project\n")
        try write("Projects/Atlas.md")
        let listed = Vault(root: root).listNotes()
        XCTAssertEqual(listed.source, .walk)
        XCTAssertEqual(listed.notes.map(\.path), ["Projects/Atlas.md"])
        XCTAssertEqual(noteCountLabel(listed.notes.count), "1 note")
    }

    func testATagsNoteWithoutTheMarkerIsANote() throws {
        try write("tags/reading.md", "# Reading list\n")
        XCTAssertEqual(Vault(root: root).listNotes().notes.map(\.path), ["tags/reading.md"])
    }

    func testCountLabel() {
        XCTAssertEqual(noteCountLabel(0), "0 notes")
        XCTAssertEqual(noteCountLabel(2), "2 notes")
        XCTAssertEqual(noteCountLabel(1_234), "\(1_234.formatted()) notes", "thousands separators as the device writes them")
    }
}
