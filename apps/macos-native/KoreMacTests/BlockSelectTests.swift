import AppKit
import XCTest
@testable import Kore_Native

/// Keys on whole selected blocks, in the editor: they go and move as blocks,
/// with one blank line left between those that stay.
@MainActor
final class BlockSelectTests: XCTestCase {
    private var root: URL!
    private var editors: NoteEditors?

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("block-select-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        editors?.close()
        try? FileManager.default.removeItem(at: root)
    }

    private let note = "# Title\n\nOne\n\nTwo\n\nThree\n\nFour\n"

    /// The note in an editor, `words` selected as blocks.
    private func editor(selecting words: String) throws -> (EditorSession, MacNoteTextView) {
        let vault = Vault(root: root)
        try note.write(to: vault.url(for: "Note.md"), atomically: true, encoding: .utf8)
        let session = EditorSession(path: "Note.md", vault: vault)
        let editors = NoteEditors([session]), view = editors.views[0]
        self.editors = editors
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        view.setSelectedRange((note as NSString).range(of: words))
        session.blockMode = true
        XCTAssertFalse(session.selectedBlocks().isEmpty)
        return (session, view)
    }

    func testBackspaceTakesSelectedBlocksOutWithNoEmptyLine() throws {
        let (_, view) = try editor(selecting: "Two\n\nThree\n")
        view.deleteBackward(nil)
        XCTAssertEqual(view.string, "# Title\n\nOne\n\nFour\n")
        XCTAssertEqual(view.selectedRange(), NSRange(location: (view.string as NSString).range(of: "Four").location, length: 0))
        view.undoManager?.undo()
        XCTAssertEqual(view.string, note, "one undo step")
    }

    func testForwardDeleteAtTheEndLeavesNoEmptyLine() throws {
        let (_, view) = try editor(selecting: "Four\n")
        view.deleteForward(nil)
        XCTAssertEqual(view.string, "# Title\n\nOne\n\nTwo\n\nThree\n")
    }

    func testSelectedBlocksMovePastTheEmptyLineBesideThem() throws {
        let (session, view) = try editor(selecting: "Two\n")
        XCTAssertTrue(session.moveBlock(up: false))
        XCTAssertEqual(view.string, "# Title\n\nOne\n\nThree\n\nTwo\n\nFour\n")
        XCTAssertTrue(session.moveBlock(up: true))
        XCTAssertEqual(view.string, note)
    }
}
