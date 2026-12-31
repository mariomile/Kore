import AppKit
import XCTest
@testable import Kore_Native

/// A table that is touched stays a table: its Markdown never shows, and the
/// caret, the keys and the words being composed are on the words of its cells.
@MainActor
final class TableCaretTests: XCTestCase {
    private static let sentence = "for a plain sentence that goes on for much longer than the column is wide, so it has to wrap"
    /// Its words wrap inside their columns.
    private static let wrapped = "Over it\n\n| Tool | Use it when |\n|---|---|\n| rake | \(sentence) |\n| can | the **tomatoes** look tired |\n| hoe |  |\n\nUnder it"
    /// Every cell fits on its line.
    private static let fitting = "Over it\n\n| Tool | Bed |\n|---|---|\n| rake | **one** |\n| hoe |  |\n\nUnder it"

    private var root: URL!
    private var editors: NoteEditors?

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-table-caret-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        editors?.close()
        editors = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func opened(_ text: String) throws -> MacNoteTextView {
        editors?.close()
        let vault = Vault(root: root), path = "Made up \(UUID().uuidString).md"
        try text.write(to: vault.url(for: path), atomically: true, encoding: .utf8)
        let opened = NoteEditors([EditorSession(path: path, vault: vault)]), view = opened.views[0]
        editors = opened
        XCTAssertTrue(opened.window.makeFirstResponder(view))
        for _ in 0..<5 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return view
    }

    private func range(_ words: String, in view: MacNoteTextView) -> NSRange { (view.string as NSString).range(of: words) }

    private func put(_ caret: Int, in view: MacNoteTextView) {
        view.setSelectedRange(NSRange(location: caret, length: 0))
        RunLoop.main.run(until: Date())
        if let page = view.textLayoutManager { page.ensureLayout(for: page.documentRange) }
    }

    private func press(_ key: Selector, _ times: Int = 1, in view: MacNoteTextView) {
        for _ in 0..<times {
            view.doCommand(by: key)
            RunLoop.main.run(until: Date())
        }
    }

    private func type(_ words: String, in view: MacNoteTextView) {
        for letter in words { view.insertText(String(letter), replacementRange: NSRange(location: NSNotFound, length: 0)) }
        RunLoop.main.run(until: Date())
    }

    private func caret(_ view: MacNoteTextView, at offset: Int) throws -> NSRect {
        try XCTUnwrap(view.glyphRect(for: NSRange(location: offset, length: 0)))
    }

    /// Every pipe, dash and mark of the table that can be seen.
    private func shownSyntax(in view: MacNoteTextView) -> [String] {
        let text = view.string as NSString, table = NSUnionRange(text.range(of: "| "), text.range(of: "|", options: .backwards))
        return (table.location..<NSMaxRange(table)).compactMap { place in
            let letter = text.substring(with: NSRange(location: place, length: 1))
            guard "|*-".contains(letter), let look = view.textStorage?.attributes(at: place, effectiveRange: nil),
                  (look[.font] as? NSFont)?.pointSize ?? 99 > 1, look[.foregroundColor] as? NSColor != .clear else { return nil }
            return "\(letter) at \(place)"
        }
    }

    func testATouchedTableShowsNoMarkdownAndNothingMoves() throws {
        for syntax in [MarkdownMarks.hide, .hybrid] {
            let kept = UserDefaults.standard.object(forKey: MacAppearance.marksKey)
            UserDefaults.standard.set(syntax.rawValue, forKey: MacAppearance.marksKey)
            defer { UserDefaults.standard.set(kept, forKey: MacAppearance.marksKey) }
            for table in [Self.wrapped, Self.fitting] {
                let view = try opened(table), seen = ["rake", "hoe", "Under it"]
                put(0, in: view)
                let before = try seen.map { try XCTUnwrap(view.glyphRect(for: range($0, in: view))) }
                for words in ["Tool", "rake", "hoe"] {
                    put(range(words, in: view).location + 1, in: view)
                    XCTAssertEqual(shownSyntax(in: view), [], "\(syntax), \(words)")
                    for (name, old) in zip(seen, before) {
                        let now = try XCTUnwrap(view.glyphRect(for: range(name, in: view)))
                        XCTAssertEqual(now.minY, old.minY, accuracy: 0.6, "\(syntax), \(words): \(name) moved")
                        XCTAssertEqual(now.minX, old.minX, accuracy: 0.6, "\(syntax), \(words): \(name) moved")
                    }
                }
            }
        }
    }

    func testTheCaretStandsAtTheLettersOfItsCell() throws {
        let view = try opened(Self.wrapped)
        for words in ["rake", "hoe", "Tool", "tomatoes"] {
            let own = range(words, in: view), frame = try XCTUnwrap(view.glyphRect(for: own))
            put(own.location, in: view)
            let start = try caret(view, at: own.location), end = try caret(view, at: NSMaxRange(own))
            XCTAssertEqual(start.minX, frame.minX, accuracy: 1, words)
            XCTAssertEqual(end.minX, frame.maxX, accuracy: 1, words)
            XCTAssertTrue(start.minY >= frame.minY - 1 && start.maxY <= frame.maxY + 1, "\(words): \(start) in \(frame)")
            XCTAssertGreaterThan(start.height, 15, words)
            XCTAssertEqual(try XCTUnwrap(view.caretRect()).minY, start.minY, accuracy: 0.5, "\(words): the bar")
        }
        // An empty cell has it at the start of its column.
        let empty = range("| hoe |  |", in: view).location + 8
        put(empty, in: view)
        XCTAssertEqual(try caret(view, at: empty).minX, try XCTUnwrap(view.glyphRect(for: range("the **", in: view))).minX, accuracy: 1.5)
        XCTAssertGreaterThan(try caret(view, at: empty).height, 15)
    }

    func testUpAndDownGoLineByLineInAWrappedCell() throws {
        let view = try opened(Self.wrapped), own = range(Self.sentence, in: view), lines = view.cellRects(for: own)
        XCTAssertGreaterThan(lines.count, 2)
        put(own.location + 3, in: view)
        let column = try caret(view, at: own.location + 3).minX
        for line in lines.dropFirst() {
            press(#selector(NSResponder.moveDown(_:)), in: view)
            let caret = try caret(view, at: view.selectedRange().location)
            XCTAssertTrue(line.minY - 1 <= caret.midY && caret.midY <= line.maxY + 1, "\(caret) is not on \(line)")
            XCTAssertEqual(caret.minX, column, accuracy: 8)
        }
        press(#selector(NSResponder.moveDown(_:)), in: view)
        let under = range("the **tomatoes** look tired", in: view)
        XCTAssertTrue(NSLocationInRange(view.selectedRange().location, under), "then the row under it, same column")
        press(#selector(NSResponder.moveUp(_:)), in: view)
        XCTAssertTrue(lines[lines.count - 1].minY - 1 <= (try caret(view, at: view.selectedRange().location)).midY, "and up to the last of its lines")
        press(#selector(NSResponder.moveUp(_:)), lines.count - 1, in: view)
        XCTAssertTrue(NSLocationInRange(view.selectedRange().location, own))
        press(#selector(NSResponder.moveUp(_:)), in: view)
        XCTAssertTrue(NSLocationInRange(view.selectedRange().location, range("Use it when", in: view)), "then the header")
        // With Shift the selection grows by a line of the cell.
        put(own.location, in: view)
        press(#selector(NSResponder.moveDownAndModifySelection(_:)), in: view)
        let selected = view.selectedRange()
        XCTAssertEqual(selected.location, own.location)
        XCTAssertTrue(selected.length > 5 && selected.length < own.length / 2, "\(selected)")
    }

    func testLeftAndRightGoFromCellToCell() throws {
        for table in [Self.wrapped, Self.fitting] {
            let view = try opened(table), rake = range("rake", in: view), hoe = range("| hoe |  |", in: view)
            put(NSMaxRange(rake), in: view)
            press(#selector(NSResponder.moveRight(_:)), in: view)
            XCTAssertEqual(view.selectedRange().location, table == Self.wrapped ? range(Self.sentence, in: view).location : range("**one**", in: view).location)
            press(#selector(NSResponder.moveLeft(_:)), in: view)
            XCTAssertEqual(view.selectedRange().location, NSMaxRange(rake))
            put(hoe.location + 5, in: view)
            press(#selector(NSResponder.moveRight(_:)), in: view)
            XCTAssertEqual(view.selectedRange().location, hoe.location + 8, "an empty cell is a stop")
            press(#selector(NSResponder.moveRight(_:)), in: view)
            XCTAssertEqual(view.selectedRange().location, range("Under it", in: view).location, "past the last cell, under the table")
            press(#selector(NSResponder.moveLeft(_:)), in: view)
            XCTAssertEqual(view.selectedRange().location, hoe.location + 8, "and back")
        }
    }

    func testTheEndsOfARowAreItsWords() throws {
        for table in [Self.wrapped, Self.fitting] {
            let view = try opened(table), rake = range("rake", in: view)
            put(rake.location + 2, in: view)
            press(#selector(NSResponder.moveToEndOfLine(_:)), in: view)
            let last = range(table == Self.wrapped ? Self.sentence : "**one**", in: view)
            XCTAssertEqual(view.selectedRange().location, NSMaxRange(last))
            press(#selector(NSResponder.moveToBeginningOfLine(_:)), in: view)
            XCTAssertEqual(view.selectedRange().location, rake.location)
        }
    }

    func testBackspaceTakesTheLetterThatShows() throws {
        let view = try opened(Self.wrapped)
        put(NSMaxRange(range("**tomatoes**", in: view)), in: view)
        press(#selector(NSResponder.deleteBackward(_:)), in: view)
        XCTAssertTrue(view.string.contains("the **tomatoe** look"), view.string)
        let one = try opened(Self.fitting)
        put(NSMaxRange(range("**one**", in: one)), in: one)
        press(#selector(NSResponder.deleteBackward(_:)), 3, in: one)
        XCTAssertTrue(one.string.contains("| rake |  |"), "the marks go with their last letter: \(one.string)")
        XCTAssertEqual(shownSyntax(in: one), [])
    }

    /// `<br>` is drawn as a new line, and is one step and one delete.
    func testALineBreakInACellIsOnePlace() throws {
        let view = try opened("| Tool | Bed |\n|---|---|\n| rake<br>spade | one |\n\nUnder it"), spade = range("spade", in: view)
        put(spade.location, in: view)
        XCTAssertGreaterThan(try caret(view, at: spade.location).minY, try caret(view, at: range("rake", in: view).location).minY + 10)
        press(#selector(NSResponder.moveLeft(_:)), in: view)
        XCTAssertEqual(view.selectedRange().location, NSMaxRange(range("rake", in: view)))
        press(#selector(NSResponder.moveRight(_:)), in: view)
        XCTAssertEqual(view.selectedRange().location, spade.location)
        press(#selector(NSResponder.deleteBackward(_:)), in: view)
        XCTAssertTrue(view.string.contains("| rakespade | one |"), view.string)
    }

    /// A space typed at the end of the words moves the caret, as anywhere.
    func testATypedSpaceShows() throws {
        for table in [Self.wrapped, Self.fitting, "| Tool | Bed |\n|---|---|\n| hoe |\n\nUnder it"] {
            let view = try opened(table), end = NSMaxRange(range("hoe", in: view))
            put(end, in: view)
            let before = try caret(view, at: end).minX
            type(" ", in: view)
            XCTAssertEqual(view.selectedRange().location, end + 1)
            XCTAssertEqual(try caret(view, at: end + 1).minX, before + 5, accuracy: 3)
            type("x", in: view)
            XCTAssertTrue(view.string.contains("| hoe x |"), view.string)
            XCTAssertEqual(shownSyntax(in: view), [])
        }
    }

    /// Japanese, dictation: the words show in their cell before they are committed.
    func testComposedWordsShowInTheirCell() throws {
        for table in [Self.wrapped, Self.fitting] {
            let view = try opened(table), rake = range("rake", in: view), nowhere = NSRange(location: NSNotFound, length: 0)
            put(NSMaxRange(rake), in: view)
            view.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0), replacementRange: nowhere)
            RunLoop.main.run(until: Date())
            XCTAssertTrue(view.hasMarkedText())
            let composed = try XCTUnwrap(view.glyphRect(for: range("日本", in: view)), "they are drawn")
            XCTAssertGreaterThan(composed.width, 20)
            XCTAssertEqual(try caret(view, at: NSMaxRange(rake) + 2).minX, composed.maxX, accuracy: 1.5)
            view.insertText("日本", replacementRange: nowhere)
            RunLoop.main.run(until: Date())
            XCTAssertTrue(view.string.contains("| rake日本 |"), view.string)
            XCTAssertEqual(shownSyntax(in: view), [])
        }
    }

    /// A press in the room beside a cell's words writes right after them, never
    /// after the space that keeps them off the pipe.
    func testAPressBesideTheWordsWritesAfterThem() throws {
        for table in [Self.wrapped, Self.fitting] {
            let view = try opened(table), hoe = range("hoe", in: view), seen = try XCTUnwrap(view.glyphRect(for: hoe))
            for room in [4, 9, 14] as [CGFloat] {
                put(0, in: view)
                try click(view, at: NSPoint(x: seen.maxX + room, y: seen.midY))
                XCTAssertEqual(view.selectedRange(), NSRange(location: NSMaxRange(hoe), length: 0), "\(room) points after the words")
            }
            press(#selector(NSResponder.moveLeft(_:)), in: view)
            XCTAssertEqual(view.selectedRange().location, NSMaxRange(hoe) - 1)
        }
    }

    private func click(_ view: MacNoteTextView, at point: NSPoint) throws {
        let window = try XCTUnwrap(view.window), place = view.convert(point, to: nil)
        let events = try [NSEvent.EventType.leftMouseDown, .leftMouseUp].map { kind in
            try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        // AppKit follows a press until the button is up: that is in the queue already.
        NSApp.postEvent(events[1], atStart: false)
        view.mouseDown(with: events[0])
        RunLoop.main.run(until: Date())
    }

    func testComposedWordsMoveNothingElse() throws {
        let view = try opened(Self.fitting)
        put(NSMaxRange(range("rake", in: view)), in: view)
        for words in ["日", "日本", "日本語"] {
            view.setMarkedText(words, selectedRange: NSRange(location: (words as NSString).length, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            RunLoop.main.run(until: Date())
            XCTAssertEqual(try XCTUnwrap(view.glyphRect(for: range("one", in: view))).minX, try XCTUnwrap(view.glyphRect(for: range("Bed", in: view))).minX, accuracy: 1.5, words)
        }
    }

    /// A row with fewer cells than the header is filled where it is clicked.
    func testAClickInAColumnTheRowLacksOpensItsCell() throws {
        for words in ["Bed", Self.sentence] {
            let view = try opened("| Tool | \(words) |\n|---|---|\n| hoe |\n\nUnder it"), hoe = try XCTUnwrap(view.glyphRect(for: range("hoe", in: view)))
            let own = range(words, in: view), end = NSMaxRange(range("| hoe |", in: view))
            let column = try XCTUnwrap(view.cellRects(for: own).first ?? view.glyphRect(for: own)).minX
            XCTAssertEqual(view.characterIndexForInsertion(at: NSPoint(x: column + 10, y: hoe.midY)), end)
            put(end, in: view)
            XCTAssertEqual(try caret(view, at: end).minX, column, accuracy: 1.5)
            type("x", in: view)
            XCTAssertTrue(view.string.contains("| hoe |x"), view.string)
        }
    }

    func testDeletingOverSeveralCellsKeepsThePipes() throws {
        let view = try opened(Self.fitting), rake = range("rake | **one**", in: view)
        view.setSelectedRange(NSRange(location: rake.location + 2, length: rake.length - 2))
        press(#selector(NSResponder.deleteBackward(_:)), in: view)
        XCTAssertTrue(view.string.contains("| ra |  |"), view.string)
        XCTAssertEqual(shownSyntax(in: view), [])
    }
}
