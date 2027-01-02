import AppKit
import SwiftUI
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

    /// ⌥⌘P on selected blocks: one page named after the heading among them,
    /// the others in it, the caret past its card; one Undo.
    func testSelectedBlocksGoIntoOnePageNamedAfterTheHeading() throws {
        let trip = "# Title\n\nBefore\n\nRome first\n\n## Trip\n\n- Hotel\n  - Two nights\n\nAfter\n"
        let (session, view) = try editor(trip, selecting: "Rome first\n\n## Trip\n\n- Hotel\n  - Two nights\n")
        session.togglePage()
        let made = view.string.replacingOccurrences(of: #"\^page-[a-z0-9]{6}"#, with: "^page-ID", options: .regularExpression)
        XCTAssertEqual(made.debugDescription, "# Title\n\nBefore\n\n- Trip ^page-ID\n\n  Rome first\n\n  - Hotel\n    - Two nights\n\nAfter\n".debugDescription)
        XCTAssertEqual(session.styler.pages.count, 1, "a closed page")
        XCTAssertFalse(session.blockMode)
        XCTAssertEqual(view.selectedRange(), NSRange(location: (view.string as NSString).range(of: "After").location, length: 0))
        view.undoManager?.undo()
        assertText(of: view, trip, "one undo step")
    }

    /// The handle's verbs take every selected block when its own is one of them.
    func testTheHandlesVerbsTakeTheSelectedBlocks() throws {
        for (grip, blocks) in [("Two", 2), ("Four", 1)] {
            let (session, _) = try editor(selecting: "Two\n\nThree\n")
            XCTAssertEqual(session.blocks(at: (note as NSString).range(of: grip).location).count, blocks, grip)
            editors?.close()
        }
    }

    /// The handle's menu on one of the selected blocks acts on them all, which
    /// stay selected, in one undo step.
    func testTheHandlesMenuActsOnEverySelectedBlock() throws {
        let day = CivilDay(.now).stored
        let picks: [(menu: [String], after: String, selected: String?)] = [
            (["Turn into", "To-do"], "One\n\n- [ ] Two\n\n- [ ] Three\n\nFour\n", "- [ ] Two\n\n- [ ] Three\n"),
            (["Turn into", "Heading 2"], "One\n\n## Two\n\n## Three\n\nFour\n", "## Two\n\n## Three\n"),
            (["Turn into", "Quote"], "One\n\n> Two\n\n> Three\n\nFour\n", "> Two\n\n> Three\n"),
            (["Turn into", "Code"], "One\n\n```\nTwo\n\nThree\n```\n\nFour\n", "```\nTwo\n\nThree\n```\n"),
            (["Date", "Today"], "One\n\n- [ ] Two [[\(day)]]\n\n- [ ] Three [[\(day)]]\n\nFour\n", "- [ ] Two [[\(day)]]\n\n- [ ] Three [[\(day)]]\n"),
            (["Move up"], "Two\n\nThree\n\nOne\n\nFour\n", "Two\n\nThree\n"),
            (["Move down"], "One\n\nFour\n\nTwo\n\nThree\n", "Two\n\nThree\n"),
            (["Delete"], "One\n\nFour\n", nil),
        ]
        for (path, after, selected) in picks {
            let (session, view) = try editor(selecting: "Two\n\nThree\n")
            try pick(path, at: "Three", session, view)
            assertText(of: view, "# Title\n\n" + after, path.joined(separator: " > "))
            if let selected {
                XCTAssertEqual((view.string as NSString).substring(with: view.selectedRange()).debugDescription, selected.debugDescription, path.joined(separator: " > "))
                XCTAssertTrue(session.blockMode, path.joined(separator: " > "))
            }
            view.undoManager?.undo()
            assertText(of: view, note, path.joined(separator: " > ") + ", one undo step")
            editors?.close()
        }
    }

    /// What is for one block alone isn't offered for several.
    func testTheMenuOfSeveralBlocksLeavesOutWhatIsForOne() throws {
        let (session, view) = try editor(selecting: "Two\n\nThree\n")
        func titles(_ words: String) throws -> [String] { try XCTUnwrap(session.blockMenu(at: (view.string as NSString).range(of: words).location)?.menu.items.map(\.title)) }
        XCTAssertFalse(try titles("Two").contains { ["Copy link", "Zoom in"].contains($0) })
        XCTAssertTrue(try titles("Four").contains("Copy link"))
    }

    /// Picks the item at `path` in the menu of the block of `words`.
    private func pick(_ path: [String], at words: String, _ session: EditorSession, _ view: MacNoteTextView) throws {
        var menu = try XCTUnwrap(session.blockMenu(at: (view.string as NSString).range(of: words).location)?.menu)
        for name in path.dropLast() { menu = try XCTUnwrap(menu.items.first { $0.title == name }?.submenu, name) }
        menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title == path.last }, path.last ?? ""))
    }

    /// Text on a page, open or closed: its mark goes, its lines come out, and
    /// the note shows them all.
    func testAPageTurnedIntoTextLeavesNothingOfThePage() throws {
        let trip = "# Title\n\n- Trip ^page-ab12cd\n  - Hotel\n\nAfter\n", at = (trip as NSString).range(of: "- Trip").location
        for isOpen in [false, true] {
            let (session, view) = try editor(trip, selecting: "After\n")
            session.blockMode = false
            if isOpen { session.openPage(at: at) }
            try pick(["Turn into", "Text"], at: "- Trip", session, view)
            assertText(of: view, "# Title\n\nTrip\n- Hotel\n\nAfter\n", "open: \(isOpen)")
            XCTAssertNil(session.styler.zoom, "open: \(isOpen)")
            view.undoManager?.undo()
            assertText(of: view, trip, "open: \(isOpen), one undo step")
            editors?.close()
        }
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
                if moves { XCTAssertTrue(session.moveBlock(up: takes == down)) }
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

    /// Lets go the grip of the block holding `words` above the line holding
    /// `target`, or at the end of the note.
    private func drag(_ words: String, before target: String?, _ session: EditorSession, _ view: MacNoteTextView) {
        guard let release = NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                               context: nil, eventNumber: 0, clickCount: 1, pressure: 0) else { return XCTFail("no event") }
        let text = view.string as NSString, line = { text.lineRange(for: text.range(of: $0)) }
        session.dropTarget = target.map { line($0).location } ?? text.length
        session.dragBlock(from: line(words), to: nil, event: release)
    }

    /// The grip of one of several selected blocks carries them all: one Undo
    /// puts them back, and they are selected after each.
    func testTheGripOfASelectedBlockCarriesThemAll() throws {
        let picked = "Two\n\nThree\n", moved = "# Title\n\nOne\n\nFour\n\nTwo\n\nThree\n"
        for grip in ["Two", "Three"] {
            let (session, view) = try editor(selecting: picked), manager = try XCTUnwrap(view.undoManager)
            let selected = { (view.string as NSString).substring(with: view.selectedRange()) }
            drag(grip, before: nil, session, view)
            assertText(of: view, moved, "by \(grip)")
            XCTAssertEqual(selected(), picked, "by \(grip)")
            XCTAssertEqual(session.selectedBlocks().count, 2, "by \(grip)")
            manager.undo()
            assertText(of: view, note, "by \(grip), one Undo")
            XCTAssertEqual(selected(), picked, "by \(grip), one Undo")
            manager.redo()
            assertText(of: view, moved, "by \(grip), redone")
            XCTAssertEqual(selected(), picked, "by \(grip), redone")
            editors?.close()
        }
    }

    /// Sync or an agent writes the note while a grip carries a block: the note stays as it came in.
    func testABlockCarriedWhileTheNoteChangesMovesNothing() throws {
        let (session, view) = try editor(selecting: "One\n")
        session.liftedFrom = view.string
        view.textStorage?.replaceCharacters(in: NSRange(location: 0, length: 0), with: "First\n\n")
        drag("Two", before: nil, session, view)
        assertText(of: view, "First\n\n" + note, "changed while it was carried")
        XCTAssertNil(session.dropTarget)
        drag("Two", before: nil, session, view)
        assertText(of: view, "First\n\n# Title\n\nOne\n\nThree\n\nFour\n\nTwo\n", "the next one moves as ever")
    }

    /// The grip of a block that is not selected carries that block alone.
    func testTheGripOfAnotherBlockLeavesTheSelectedOnes() throws {
        let (session, view) = try editor(selecting: "Two\n\nThree\n")
        drag("Four", before: "One", session, view)
        assertText(of: view, "# Title\n\nFour\n\nOne\n\nTwo\n\nThree\n", "Four alone")
    }

    /// A number that gets shorter where the blocks land takes no other item
    /// into the selection.
    func testItemsMovedTogetherStaySelectedAsTheyCountOn() throws {
        let ways: [(String, (EditorSession, MacNoteTextView) -> Void)] = [
            ("dragged", { session, view in self.drag("Dry", before: "Rope", session, view) }),
            ("moved with the keys", { session, _ in XCTAssertTrue(session.moveBlock(up: true)) }),
        ]
        for (name, move) in ways {
            let (session, view) = try editor("8. Oil\n9. Rope\n10. Dry\n11. Tide\n\nEnd\n", selecting: "10. Dry\n11. Tide\n")
            move(session, view)
            assertText(of: view, "8. Oil\n9. Dry\n10. Tide\n11. Rope\n\nEnd\n", name)
            XCTAssertEqual((view.string as NSString).substring(with: view.selectedRange()), "9. Dry\n10. Tide\n", name)
            editors?.close()
        }
    }

    /// An item let go in another place of its list, or moved with ⌥⇧↑: the next
    /// letter goes in its words, never before its marker, and Undo leaves the
    /// caret in the item it put back, with nothing selected.
    func testAMovedItemTakesTheNextLetterInItsWords() throws {
        let levels = "- Tide\n\t1. Oil\n\t2. Rope\n\t3. Dry\n\nEnd\n", moved = "- Tide\n\t1. Dry\n\t2. Oil\n\t3. Rope\n\nEnd\n"
        let ways: [(String, (EditorSession, MacNoteTextView) -> Void)] = [
            ("dragged", { session, view in self.drag("Dry", before: "Oil", session, view) }),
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

    /// ↑↓ on a selected block select the one beside it, over a divider too, and stay on the last.
    func testPlainArrowsSelectTheBlockBeside() throws {
        let (session, view) = try editor("# Title\n\nOne\n\n---\n\n- two\n", selecting: "One\n")
        let selected = { (view.string as NSString).substring(with: view.selectedRange()) }
        for (key, words) in [(#selector(NSResponder.moveDown(_:)), "---\n"), (#selector(NSResponder.moveDown(_:)), "- two\n"), (#selector(NSResponder.moveDown(_:)), "- two\n"),
                             (#selector(NSResponder.moveUp(_:)), "---\n"), (#selector(NSResponder.moveUp(_:)), "One\n"), (#selector(NSResponder.moveUp(_:)), "One\n")] {
            view.doCommand(by: key)
            XCTAssertEqual(selected(), words, "\(key)")
            XCTAssertTrue(session.blockMode, "\(key)")
        }
    }

    /// ⇧← gives back the block ⇧→ took, and goes back to words.
    func testShiftLeftGivesABlockBack() throws {
        let (session, view) = try editor(selecting: "One\n")
        session.blockMode = false
        view.setSelectedRange(NSRange(location: (note as NSString).range(of: "One").location, length: 0))
        let right = #selector(NSResponder.moveRightAndModifySelection(_:)), left = #selector(NSResponder.moveLeftAndModifySelection(_:))
        while !session.blockMode, view.selectedRange().length < 12 { view.doCommand(by: right) }
        XCTAssertEqual((view.string as NSString).substring(with: view.selectedRange()), "One\n\nTwo\n")
        view.doCommand(by: left)
        XCTAssertEqual((view.string as NSString).substring(with: view.selectedRange()), "One\n")
        view.doCommand(by: left)
        XCTAssertFalse(session.blockMode)
        XCTAssertEqual((view.string as NSString).substring(with: view.selectedRange()), "One")
    }

    /// Read alone, a block's lines are picked and moved with the keys as anywhere, and stay in it.
    func testEscSelectsABlockInAZoom() throws {
        let list = "# Title\n\n- a\n  - one\n  - two\n- b\n", (session, view) = try editor(list, selecting: "- b\n")
        session.blockMode = false
        session.zoom(into: (list as NSString).range(of: "- a\n  - one\n  - two\n"))
        view.setSelectedRange(NSRange(location: (list as NSString).range(of: "two").location, length: 0))
        view.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        XCTAssertNotNil(session.styler.zoom)
        XCTAssertEqual((view.string as NSString).substring(with: view.selectedRange()), "  - two")
        XCTAssertFalse(session.moveBlock(up: false))
        XCTAssertTrue(session.moveBlock(up: true))
        assertText(of: view, "# Title\n\n- a\n  - two\n  - one\n- b\n", "moved")
        XCTAssertFalse(session.moveBlock(up: true), "the block's own line stays on top")
        view.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        XCTAssertEqual(view.selectedRange().length, 0)
        XCTAssertNotNil(session.styler.zoom)
    }

    /// The menu of another block's grip leaves the caret in its words.
    func testAMenuVerbLeavesTheCaretInItsWords() throws {
        for (path, left) in [(["Move down"], "# Title\n\nTwo\n\nOne\n\nThree\n\nFour\n"), (["Duplicate"], "# Title\n\nOne\n\nOne\n\nTwo\n\nThree\n\nFour\n"),
                             (["Delete"], "# Title\n\nTwo\n\nThree\n\nFour\n"), (["Turn into", "Bullet list"], "# Title\n\n- One\n\nTwo\n\nThree\n\nFour\n")] {
            let (session, view) = try editor(selecting: "Three\n")
            session.blockMode = false
            view.setSelectedRange(NSRange(location: (note as NSString).range(of: "Three").location + 2, length: 0))
            try pick(path, at: "One", session, view)
            assertText(of: view, left, "\(path)")
            XCTAssertEqual(view.selectedRange(), NSRange(location: (left as NSString).range(of: "Three").location + 2, length: 0), "\(path)")
            view.undoManager?.undo()
            assertText(of: view, note, "\(path), one Undo")
            editors?.close()
        }
    }

    /// A title picked alone takes its section, by the keys, the menu and the grip.
    func testATitleTakesItsSection() throws {
        let plan = "# Title\n\n## A\n\na\n\n## B\n\nb\n", swapped = "# Title\n\n## B\n\nb\n\n## A\n\na\n"
        let ways: [(String, (EditorSession, MacNoteTextView) throws -> Void)] = [
            ("keys", { session, _ in XCTAssertTrue(session.moveBlock(up: false)) }),
            ("menu", { session, view in try self.pick(["Move down"], at: "## A", session, view) }),
            ("grip", { session, view in self.drag("## A", before: nil, session, view) }),
        ]
        for (name, move) in ways {
            let (session, view) = try editor(plan, selecting: "## A\n")
            try move(session, view)
            assertText(of: view, swapped, name)
            view.undoManager?.undo()
            assertText(of: view, plan, "\(name), one Undo")
            editors?.close()
        }
    }

    /// The list a deleted block leaves counts on from the number it started with.
    func testTheListADeletedItemLeavesCountsOnFromItsFirstNumber() throws {
        for (list, picked, left) in [("3. a\n4. b\n5. c\n", "3. a\n", "3. b\n4. c\n"), ("1. a\n2. b\n3. c\n", "2. b\n", "1. a\n2. c\n")] {
            let (_, view) = try editor(list, selecting: picked)
            view.deleteBackward(nil)
            assertText(of: view, left, picked)
            view.undoManager?.undo()
            assertText(of: view, list, "one Undo")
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

    /// Off its window the words have no place: the bar stood at the page's top
    /// when the page came back.
    func testAPageLeftBeforeTheBarShowsComesBackWithoutIt() throws {
        for leaves in [false, true] {
            let (session, view) = try editor(selecting: "Two\n")
            let page = try XCTUnwrap(view.superview)
            session.selectionBar.view = view
            view.window?.makeFirstResponder(view)
            view.setSelectedRange((note as NSString).range(of: "Three\n"))
            if leaves { view.removeFromSuperview() }
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            if leaves { page.addSubview(view) }
            XCTAssertEqual(view.subviews.contains { $0 is NSHostingView<SelectionPill> }, !leaves, leaves ? "left" : "stays")
            editors?.close()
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
