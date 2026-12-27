import AppKit
import XCTest
@testable import Kore_Native

/// The shared table of the keys on the real editor, as the keyboard presses
/// them, in a note and in an open page. The iPhone runs the same one on its own.
@MainActor
final class NoteKeysEditorTests: XCTestCase {
    private var root: URL!
    private var opened: [NoteEditors] = []

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-note-keys-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        UserDefaults.standard.removeObject(forKey: MacAppearance.bulletAfterHeadingKey)
    }

    override func tearDown() async throws {
        opened.forEach { $0.close() }
        opened = []
        try? FileManager.default.removeItem(at: root)
    }

    func testEveryKeyLeavesWhatTheTableSays() throws {
        try run(NoteKeyCase.all.map { (nil, $0) })
    }

    func testEveryKeyInAPageLeavesWhatTheTableSays() throws {
        try run(NoteKeyCase.inPage.map { ($0.page, $0.row) })
    }

    /// What is open holds all that is written in it, a code block's marks and
    /// a marker before its first letter too: the caret may go on there.
    func testAnOpenBlockGrowsWithWhatIsWrittenInIt() throws {
        let cases: [(page: String, start: String, keys: [NoteKeyCase.Key], shows: String)] = [
            ("- Trip", "- Trip\n  - One\n  ``‸\n- Next", [.type("`swift"), .enter, .type("x")], "- Trip\n  - One\n  ```swift\n  x‸\n"),
            ("- Trip", "- Trip\n  - One\n  /code‸\n- Next", [.pick(.code), .type("x")], "- Trip\n  - One\n  ```\n  x‸\n  ```\n"),
            ("Plan", "Plan /heading 1‸\n\nNext", [.pick(.heading1), .type("x")], "# Plan x‸\n"),
        ]
        for (page, start, keys, shows) in cases {
            let (text, selection) = NoteKeyCase.parse(start)
            let view = try open(text, page: page)
            view.setSelectedRange(selection)
            for key in keys { press(key, in: view) }
            let shown = try XCTUnwrap(view.styler?.zoom)
            let left = NoteKeyCase.mark((view.string as NSString).substring(with: shown), NSRange(location: view.selectedRange().location - shown.location, length: 0))
            XCTAssertEqual(left, shows, "\(keys) in \(start.debugDescription)")
        }
    }

    /// One Undo takes back one key, whatever it wrote.
    func testUndoTakesAKeyBackWhole() throws {
        for (start, key) in [("1. a‸\n2. b", NoteKeyCase.Key.enter), ("- a\n- ‸\n\nb", .enter), ("- a\n- b‸\n\t- c", .tab), ("1. a‸\n2. b\n3. c", .forwardDelete), ("1. a\nb /numbered‸\n2. c", .pick(.numbered)), ("a /table‸\nb", .pick(.table)), ("- t\n  - **1. One‸**\n\n    text", .numbers), ("⟦1) a\n\ntext\n\n2) b⟧", .numbers), ("- a\n\nb‸", .tab)] {
            let (text, selection) = NoteKeyCase.parse(start)
            let view = try open(text, page: nil)
            view.setSelectedRange(selection)
            press(key, in: view)
            XCTAssertNotEqual(view.string, text, "\(key) wrote nothing in \(start.debugDescription)")
            view.undoManager?.undo()
            XCTAssertEqual(view.string, text, "\(key) in \(start.debugDescription)")
        }
    }

    /// A typing rule writes over the letters just typed (`1. ` makes a number
    /// of a bullet, `-> ` an arrow): Undo goes on back past them.
    func testWhatATypingRuleWritesOverIsUndoneToo() throws {
        for typed in ["1. a", "[] a", "-> a", "+ a", "a -> b"] {
            for keys in [[], [NoteKeyCase.Key.enter], [.enter, .tab]] {
                let (text, selection) = NoteKeyCase.parse("- Tide‸\n\nEnd"), view = try open(text, page: nil)
                view.setSelectedRange(selection)
                for key in keys + [.type(typed)] { press(key, in: view) }
                let written = view.string, undo = try XCTUnwrap(view.undoManager)
                for pass in 1...2 {
                    while undo.canUndo { undo.undo() }
                    XCTAssertEqual(view.string, text, "undone, pass \(pass): \(typed) after \(keys)")
                    while undo.canRedo { undo.redo() }
                    XCTAssertEqual(view.string, written, "redone, pass \(pass): \(typed) after \(keys)")
                }
            }
        }
    }

    /// Each line and each cell takes its own marks, and one Undo takes them back.
    func testAMarkOverSeveralLinesIsOneStep() throws {
        for row in NoteKeyCase.marks {
            let (text, selection) = NoteKeyCase.parse(row.start)
            let view = try open(text, page: nil)
            view.setSelectedRange(selection)
            view.mark(row.kind)
            RunLoop.main.run(until: Date())
            XCTAssertEqual(view.string, row.givesWhole ?? row.gives, row.start.debugDescription)
            view.undoManager?.undo()
            XCTAssertEqual(view.string, text, "undone: \(row.start.debugDescription)")
        }
    }

    /// Numbers written in the words of a paste are counted, and one Undo gives
    /// the words back as they came.
    func testAPasteCountsTheNumbersInItsWords() throws {
        let board = NSPasteboard(name: NSPasteboard.Name("kore.tests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        for row in NoteKeyCase.pastes {
            let (text, selection) = NoteKeyCase.parse(row.start)
            let view = try open(text, page: nil)
            view.clipboard = board
            board.clearContents()
            board.setString(row.pasted, forType: .string)
            view.setSelectedRange(selection)
            view.paste(nil)
            XCTAssertEqual(NoteKeyCase.mark(view.string, view.selectedRange()), row.gives ?? row.lands, row.id)
            RunLoop.main.run(until: Date())
            if row.gives != nil {
                view.undoManager?.undo()
                XCTAssertEqual(view.string, NoteKeyCase.parse(row.lands).text, "\(row.id), one Undo")
            }
            view.undoManager?.undo()
            XCTAssertEqual(view.string, text, "\(row.id), all of it undone")
        }
    }

    /// ⌘] and ⌘[ on an item are Tab and Shift-Tab.
    func testTheNestShortcutsAreTab() throws {
        let rows = NoteKeyCase.tab.filter { $0.id.hasPrefix("TAB-0") && NoteKeyCase.parse($0.start).selection.length == 0 }
        var pressed = 0
        for row in rows where row.keys == [.tab] || row.keys == [.backtab] {
            let (text, selection) = NoteKeyCase.parse(row.start)
            let view = try open(text, page: nil)
            view.setSelectedRange(selection)
            guard try XCTUnwrap(view.session).run(.nest(row.keys == [.tab] ? 1 : -1)) else { continue }
            pressed += 1
            XCTAssertEqual(NoteKeyCase.mark(view.string, view.selectedRange()), row.expect, row.id)
        }
        XCTAssertGreaterThan(pressed, 3)
    }

    /// By word or to the line's edge a delete stops where the cell's words do,
    /// bold ones in the cell beyond too, also in a note with a page in it.
    func testALongDeleteStaysInItsCell() throws {
        let word = #selector(NSResponder.deleteWordBackward(_:)), line = #selector(NSResponder.deleteToBeginningOfLine(_:)), wordAhead = #selector(NSResponder.deleteWordForward(_:))
        let under = "| Berth | Boat |\n| --- | --- |\n| **one** | Oar |\n"
        let cases: [(start: String, key: Selector, expect: String)] = [
            (under + "‸", word, "| Berth | Boat |\n| --- | --- |\n| **one** | Oarx‸ |"),
            (under + "‸", line, "| Berth | Boat |\n| --- | --- |\n| **one** | Oarx‸ |"),
            (under + "\n‸Tide", word, "| Berth | Boat |\n| --- | --- |\n| **one** | Oarx‸ |\n\nTide"),
            ("| Berth | Boat |\n| --- | --- |\n| **one** | Oar‸ |", word, "| Berth | Boat |\n| --- | --- |\n| **one** | x‸ |"),
            ("| Berth | Boat |\n| --- | --- |\n| two | Oar‸ |", line, "| Berth | Boat |\n| --- | --- |\n| two | x‸ |"),
            ("| Berth | Boat |\n| --- | --- |\n| two | **!**‸ |", word, "| Berth | Boat |\n| --- | --- |\n| two | x‸ |"),
            ("| Berth | Boat‸ |\n| --- | --- |\n| **one** | Oar |", wordAhead, "| Berth | Boatx‸ |\n| --- | --- |\n| **one** | Oar |"),
            ("Tide‸\n\n| Berth | Boat |\n| --- | --- |", wordAhead, "Tidex‸\n\n| Berth | Boat |\n| --- | --- |"),
        ]
        for page in ["", "\n\n- Plan ^page-f0und1"] {
            for (start, key, expect) in cases {
                let (text, selection) = NoteKeyCase.parse(start + page), view = try open(text, page: nil)
                view.setSelectedRange(selection)
                view.doCommand(by: key)
                press(.type("x"), in: view)
                XCTAssertEqual(NoteKeyCase.mark(view.string, view.selectedRange()), expect + page, "\(key) in \((start + page).debugDescription)")
            }
        }
        // Words before a bold cell's: its marks stay with it.
        let (text, selection) = NoteKeyCase.parse("| Berth | Boat |\n| --- | --- |\n| **one** | ‸Oar |"), view = try open(text, page: nil)
        view.setSelectedRange(selection)
        view.doCommand(by: word)
        XCTAssertEqual(view.string, text)
    }

    private func run(_ rows: [(page: String?, row: NoteKeyCase)]) throws {
        var unreachable: [String] = []
        for (page, row) in rows {
            let (text, selection) = NoteKeyCase.parse(row.start)
            let view = try open(text, page: page)
            view.setSelectedRange(selection)
            // Lines picked in several blocks take the blocks whole, before the
            // key or after it: it changes the same words.
            let steps = row.keys.allSatisfy { [.tab, .backtab, .numbers].contains($0) }
            let isWhole = steps && view.session?.blockMode == true && view.selectedRange() != selection
            // A caret never rests in a mark the page hides.
            guard view.string == text, isWhole || view.selectedRange() == selection else { unreachable.append(row.id); continue }
            for key in row.keys { press(key, in: view) }
            let left = NoteKeyCase.mark(view.string, view.selectedRange()), expect = NoteKeyCase.parse(row.expect), story = "\(row.id): \(row.start.debugDescription)"
            if isWhole || steps && view.session?.blockMode == true && NSUnionRange(view.selectedRange(), expect.selection) == view.selectedRange() {
                XCTAssertEqual(view.string, expect.text, "\(story), its blocks whole")
            } else {
                XCTAssertEqual(left, row.expect, "\(story) gave \(left.debugDescription)")
            }
        }
        XCTAssertLessThan(unreachable.count, 5, "rows the editor never pressed a key in: \(unreachable)")
    }

    /// The note in an editor with the keyboard, the page headed by `page` open.
    private func open(_ text: String, page: String?) throws -> MacNoteTextView {
        opened.popLast()?.close()
        let vault = Vault(root: root), path = "Made up \(UUID().uuidString).md"
        try text.write(to: vault.url(for: path), atomically: true, encoding: .utf8)
        let session = EditorSession(path: path, vault: vault), editors = NoteEditors([session]), view = editors.views[0]
        opened.append(editors)
        XCTAssertTrue(try XCTUnwrap(view.window).makeFirstResponder(view))
        if let page {
            let note = text as NSString
            session.zoom(into: try XCTUnwrap(BlockZoomPath.zoomRange(in: note, at: note.range(of: page).location)))
        }
        return view
    }

    private func press(_ key: NoteKeyCase.Key, in view: MacNoteTextView) {
        switch key {
        case .enter: view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        case .lineBreak: view.doCommand(by: #selector(NSResponder.insertLineBreak(_:)))
        case .backspace: view.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        case .forwardDelete: view.doCommand(by: #selector(NSResponder.deleteForward(_:)))
        case .tab: view.doCommand(by: #selector(NSResponder.insertTab(_:)))
        case .backtab: view.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
        case .numbers: _ = view.session?.run(.numbers)
        case .type(let words):
            // Lines come at once, as a paste writes them.
            for part in words.contains("\n") ? [words] : words.map(String.init) { view.insertText(part, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        // Typed already: what it finds first is what Return picks.
        case .pick:
            view.session?.slash.update()
            view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        }
        // The turn AppKit gives a key, so each is its own undo step.
        RunLoop.main.run(until: Date())
    }
}
