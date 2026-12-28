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
    private func editor(_ note: String? = nil, selecting words: String) throws -> (EditorSession, MacNoteTextView) {
        let note = note ?? self.note
        let vault = Vault(root: root)
        try note.write(to: vault.url(for: "Note.md"), atomically: true, encoding: .utf8)
        let session = EditorSession(path: "Note.md", vault: vault)
        let editors = NoteEditors([session]), view = editors.views[0]
        self.editors = editors
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        assertText(of: view, note, "as it opens")
        view.setSelectedRange((note as NSString).range(of: words))
        session.blockMode = true
        XCTAssertFalse(session.selectedBlocks().isEmpty)
        return (session, view)
    }

    /// Both texts on one line: CI's log keeps only the first one of a failure.
    private func assertText(of view: MacNoteTextView, _ text: String, _ message: String, line: UInt = #line) {
        XCTAssertEqual(view.string.debugDescription, text.debugDescription, message, line: line)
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

    /// Blocks taken with ⇧↑ or ⇧↓ from a caret go back with the other one, the
    /// block the caret was in stays; also once they moved together.
    func testShiftArrowsGiveBackTheBlockTheyTook() throws {
        let up = #selector(NSResponder.moveUpAndModifySelection(_:)), down = #selector(NSResponder.moveDownAndModifySelection(_:))
        for (takes, gives, taken) in [(up, down, "One\n\nTwo\n"), (down, up, "Two\n\nThree\n")] {
            for moves in [false, true] {
                let (session, view) = try editor(selecting: "Two\n")
                func picked() -> String { (view.string as NSString).substring(with: view.selectedRange()) }
                session.blockMode = false
                view.setSelectedRange(NSRange(location: (note as NSString).range(of: "Two").location + 1, length: 0))
                view.doCommand(by: takes)
                XCTAssertEqual(picked(), taken, "one press, over the line out of sight: \(takes)")
                if moves { XCTAssertTrue(session.moveSelectedBlocks(up: takes == down)) }
                view.doCommand(by: gives)
                XCTAssertEqual(picked(), "Two\n", "\(takes), then \(gives), moved: \(moves)")
                XCTAssertTrue(session.blockMode, "the block stays picked")
                editors?.close()
            }
        }
    }

    /// From a block's first letter ⇧↓ takes its words, then it and the next
    /// one whole, though the end that moves rests before the third.
    func testShiftDownFromTheFirstLetterTakesWholeBlocks() throws {
        let (session, view) = try editor(selecting: "Two\n")
        session.blockMode = false
        view.setSelectedRange(NSRange(location: (note as NSString).range(of: "Two").location, length: 0))
        let down = #selector(NSResponder.moveDownAndModifySelection(_:)), up = #selector(NSResponder.moveUpAndModifySelection(_:))
        view.doCommand(by: down)
        XCTAssertFalse(session.blockMode, "one block is still text")
        view.doCommand(by: down)
        XCTAssertEqual(session.selectedBlocks().map { (view.string as NSString).substring(with: $0) }, ["Two\n", "Three\n"])
        view.doCommand(by: up)
        XCTAssertEqual((view.string as NSString).substring(with: view.selectedRange()), "Two\n")
    }

    /// The same when another key took the blocks, here all to the note's end.
    func testShiftUpGivesBackWhatShiftCommandDownTook() throws {
        let (session, view) = try editor(selecting: "Two\n")
        session.blockMode = false
        view.setSelectedRange(NSRange(location: (note as NSString).range(of: "Two").location + 1, length: 0))
        view.doCommand(by: #selector(NSResponder.moveToEndOfDocumentAndModifySelection(_:)))
        XCTAssertEqual((view.string as NSString).substring(with: view.selectedRange()), "Two\n\nThree\n\nFour\n")
        view.doCommand(by: #selector(NSResponder.moveUpAndModifySelection(_:)))
        XCTAssertEqual((view.string as NSString).substring(with: view.selectedRange()), "Two\n\nThree\n")
    }

    private let list = "# Title\n\nWords\n\n- one\n  - under\n- two\n\n## Then\n\n1. three\n2. four\n"
    private let nested = "# Title\n\nWords\n\n  - one\n    - under\n  - two\n\n## Then\n\n  1. three\n  2. four\n"

    /// Words, a heading and two lists: Tab, or ⌘], moves every item, whatever
    /// the selection starts with, and it all stays selected.
    func testEverySelectedItemNestsTogether() throws {
        let keys: [(String, (EditorSession, MacNoteTextView, Int) -> Void)] = [
            ("Tab", { _, view, step in view.doCommand(by: step > 0 ? #selector(NSResponder.insertTab(_:)) : #selector(NSResponder.insertBacktab(_:))) }),
            ("⌘]", { session, _, step in XCTAssertTrue(session.run(.nest(step))) }),
        ]
        for (name, press) in keys {
            let picks: [(String, String?)] = [("blocks", String(list.dropFirst("# Title\n\n".count))), ("⌘A", nil)]
            for (pick, words) in picks {
                let (session, view) = try editor(list, selecting: words ?? "Words\n")
                if words == nil { view.selectAll(nil) }
                let start = view.selectedRange().location
                press(session, view, 1)
                assertText(of: view, nested, "\(name) on \(pick)")
                XCTAssertEqual(view.selectedRange().location, start, "\(name) on \(pick)")
                XCTAssertGreaterThanOrEqual(NSMaxRange(view.selectedRange()), (nested as NSString).length - 1, "\(name) on \(pick): all of it stays selected")
                view.undoManager?.undo()
                assertText(of: view, list, "\(name) on \(pick): one undo step")
                view.undoManager?.redo()
                view.setSelectedRange(NSRange(location: start, length: (nested as NSString).length - start))
                press(session, view, -1)
                assertText(of: view, list, "\(name) on \(pick), and back")
                editors?.close()
            }
        }
    }

    /// An item alone nests only under one above it; words alone never do.
    func testBlocksWithNoLevelStay() throws {
        for words in ["Words\n", "- one\n  - under\n"] {
            let (_, view) = try editor(list.replacingOccurrences(of: "Words\n\n", with: words == "Words\n" ? "Words\n\n## Now\n\n" : "Words\n\n"), selecting: words)
            let before = view.string
            view.doCommand(by: #selector(NSResponder.insertTab(_:)))
            XCTAssertEqual(view.string, before, words)
            editors?.close()
        }
    }

    func testSelectedBlocksMovePastTheEmptyLineBesideThem() throws {
        let (session, view) = try editor(selecting: "Two\n")
        XCTAssertTrue(session.moveBlock(up: false))
        XCTAssertEqual(view.string, "# Title\n\nOne\n\nThree\n\nTwo\n\nFour\n")
        XCTAssertTrue(session.moveBlock(up: true))
        XCTAssertEqual(view.string, note)
    }

    /// An item let go in another place of its list, or moved with ⌥⇧↑: the next
    /// letter goes in its words, never before its marker, and Undo leaves the
    /// caret in the item it put back, with nothing selected.
    func testAMovedItemTakesTheNextLetterInItsWords() throws {
        let levels = "- Tide\n\t1. Oil\n\t2. Rope\n\t3. Dry\n\nEnd\n", moved = "- Tide\n\t1. Dry\n\t2. Oil\n\t3. Rope\n\nEnd\n"
        let release = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                       context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        let ways: [(String, (EditorSession, MacNoteTextView) -> Void)] = [
            ("dragged", { session, view in
                let text = view.string as NSString
                session.dropTarget = text.lineRange(for: text.range(of: "Oil")).location
                session.dragBlock(from: text.lineRange(for: text.range(of: "Dry")), to: nil, event: release)
            }),
            ("moved with the keys", { session, view in
                view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "Dry").location, length: 0))
                XCTAssertTrue(session.moveBlock(up: true))
                XCTAssertTrue(session.moveBlock(up: true))
            }),
        ]
        for (name, move) in ways {
            let (session, view) = try editor(levels, selecting: "\t3. Dry\n")
            session.blockMode = false
            view.setSelectedRange(NSRange(location: 2, length: 0))
            let manager = try XCTUnwrap(view.undoManager), word = { (view.string as NSString).range(of: "Dry").location }
            move(session, view)
            assertText(of: view, moved, name)
            XCTAssertEqual(view.selectedRange(), NSRange(location: word(), length: 0), name)
            while manager.canUndo { manager.undo() }
            assertText(of: view, levels, "\(name), undone")
            XCTAssertEqual(view.selectedRange(), NSRange(location: word(), length: 0), "\(name), undone")
            while manager.canRedo { manager.redo() }
            assertText(of: view, moved, "\(name), redone")
            XCTAssertEqual(view.selectedRange(), NSRange(location: word(), length: 0), "\(name), redone")
            view.insertText("z", replacementRange: NSRange(location: NSNotFound, length: 0))
            assertText(of: view, moved.replacingOccurrences(of: "Dry", with: "zDry"), "\(name), then a letter")
            editors?.close()
        }
    }

    /// The item under a deleted one takes the next letter in its words too.
    func testTheItemUnderADeletedOneTakesTheNextLetterInItsWords() throws {
        let (_, view) = try editor(items, selecting: "- two\n")
        view.deleteBackward(nil)
        view.insertText("z", replacementRange: NSRange(location: NSNotFound, length: 0))
        assertText(of: view, "# Title\n\n- one\n- zthree\n", "after Backspace")
    }

    /// The format bar and the link menu open under the selected words, not under
    /// the line below that a whole block's selection ends on.
    func testTheBarStandsUnderTheLastSelectedLine() throws {
        let (_, view) = try editor(selecting: "Two\n")
        let words = SelectionBar.end(of: (note as NSString).range(of: "Two"), in: view)
        XCTAssertGreaterThan(words.height, 0)
        for selected in ["Two\n", "One\n\nTwo\n\n"] {
            XCTAssertEqual(SelectionBar.end(of: (note as NSString).range(of: selected), in: view), words, selected.debugDescription)
        }
    }

    private let items = "# Title\n\n- one\n- two\n- three\n"

    /// Letters, and a word composed first, go in the selected block's place:
    /// its line break stays, so the next item never joins it.
    func testWordsOverASelectedBlockTakeItsWordsAlone() throws {
        let typed: [(String, (MacNoteTextView) -> Void)] = [
            ("letters", { view in "New".forEach { view.insertText(String($0), replacementRange: Self.none) } }),
            ("composed", { view in
                view.setMarkedText("Ne", selectedRange: NSRange(location: 2, length: 0), replacementRange: Self.none)
                view.insertText("New", replacementRange: Self.none)
            }),
        ]
        for (name, type) in typed {
            let (session, view) = try editor(items, selecting: "- two\n")
            type(view)
            assertText(of: view, "# Title\n\n- one\n- New\n- three\n", name)
            XCTAssertEqual(view.selectedRange(), NSRange(location: (view.string as NSString).range(of: "New").location + 3, length: 0), name)
            XCTAssertFalse(session.blockMode, name)
            // A composed word is a step by itself: it comes in later than the block goes.
            for _ in 0..<2 where view.string != items { view.undoManager?.undo() }
            assertText(of: view, items, "\(name): Undo brings the block back")
            editors?.close()
        }
    }

    private static let none = NSRange(location: NSNotFound, length: 0)

    /// What is pasted over a selected block stands in its place alone.
    func testAPasteOverASelectedBlockTakesItsPlace() throws {
        let board = NSPasteboard(name: NSPasteboard.Name("kore.tests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let code = "# Title\n\n- one\n\n```\nlet a\n```\n\nLast\n"
        for (note, words, pasted, left) in [
            (items, "- two\n", "new", "# Title\n\n- one\n- new\n- three\n"),
            (items, "- two\n", "- x\n- y\n", "# Title\n\n- one\n- x\n- y\n- three\n"),
            (items, "- two\n", "x\ny", "# Title\n\n- one\n- x\n  y\n- three\n"),
            (items, "- three\n", "https://kore.app/x", "# Title\n\n- one\n- two\n- https://kore.app/x\n"),
            (code, "```\nlet a\n```\n", "new", "# Title\n\n- one\n\nnew\n\nLast\n"),
            (code, "Last\n", "```\nlet b\n```\n", "# Title\n\n- one\n\n```\nlet a\n```\n\n```\nlet b\n```\n"),
        ] {
            let (_, view) = try editor(note, selecting: words)
            board.clearContents()
            board.setString(pasted, forType: .string)
            view.clipboard = board
            view.paste(nil)
            assertText(of: view, left, "\(pasted.debugDescription) over \(words.debugDescription)")
            view.undoManager?.undo()
            assertText(of: view, note, "\(pasted.debugDescription) over \(words.debugDescription): one undo step")
            editors?.close()
        }
    }
}
