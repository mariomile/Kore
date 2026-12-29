import XCTest
@testable import Kore_Native

final class NotePreviewRequestTests: XCTestCase {
    private let note = NoteSummary(path: "Bay.md", title: "Bay", preview: "", modified: .now, folder: "")

    func testReplacingTheSearchSnippetDoesNotRestartThePreview() {
        let request = NotePreview.Request(note: note, words: ["boats"])
        var result = note
        result.preview = "…the boats in the bay…"
        XCTAssertEqual(request, NotePreview.Request(note: result, words: ["boats"]))

        result.modified = note.modified.addingTimeInterval(1)
        XCTAssertNotEqual(request, NotePreview.Request(note: result, words: ["boats"]))
        result = note
        result.title = "Harbour"
        XCTAssertNotEqual(request, NotePreview.Request(note: result, words: ["boats"]))
        let copy = NoteSummary(path: "Archive/Bay.md", title: note.title, preview: "", modified: note.modified, folder: "Archive")
        XCTAssertNotEqual(request, NotePreview.Request(note: copy, words: ["boats"]))
    }

    func testIncrementalPreviewKeepsEmptyLinesAndSkipsMultilineComments() {
        let text = "# Bay\nOne\n\n<!-- hidden\nstill hidden\n-->Two\n"
        XCTAssertEqual(NotePreview.previewBody(text, title: "Bay"), "One\n\nTwo\n")
        let visible = Array(repeating: "Waves", count: 60).joined(separator: "\n")
        XCTAssertEqual(NotePreview.previewBody(visible + "\nBeyond", title: "Bay"), visible)
    }

    func testTheExcerptAndItsHighlightsMoveTogether() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        let text = "# Bay\n- Early\n" + String(repeating: "- More\n", count: 70) + "- Late\n"
        try text.write(to: vault.url(for: note.path), atomically: true, encoding: .utf8)

        let first = NotePreview.Request(note: note, words: ["early"])
        let last = NotePreview.Request(note: note, words: ["late"])
        XCTAssertNotEqual(first, last)
        let start = try XCTUnwrap(first.read(from: vault))
        let end = try XCTUnwrap(last.read(from: vault))
        XCTAssertEqual(start.words, ["early"])
        XCTAssertEqual(end.words, ["late"])
        XCTAssertEqual(start.blocks.count, 60)
        guard case .bullet("Early", _, _)? = start.blocks.first,
              case .bullet("Late", _, _)? = end.blocks.last else {
            return XCTFail("Each query should render its own matching list item")
        }
    }

    func testACancelledRequestDoesNotReturnTheOldExcerpt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        try "Words".write(to: vault.url(for: note.path), atomically: true, encoding: .utf8)
        let request = NotePreview.Request(note: note, words: [])
        XCTAssertNotNil(request.read(from: vault))
        let cancelled = await Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return request.read(from: vault)
        }.value
        XCTAssertNil(cancelled)
    }
}
