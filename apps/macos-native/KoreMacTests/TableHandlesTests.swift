import AppKit
import XCTest
@testable import Kore_Native

/// A table changed by hand on the real editor: by its handles, its keys and
/// its menu. Each is one Undo, and the caret stays in the words it was in.
@MainActor
final class TableHandlesTests: XCTestCase {
    private static let table = "| Tool | Uses |\n|---|---|\n| rake | 10 |\n| can | 9 |\n| hoe | 2 |"
    private static let text = "Over it\n\n\(table)\n\nUnder it"

    private var root: URL!
    private var editors: NoteEditors?

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-table-hands-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        editors?.close()
        editors = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func opened(_ text: String = TableHandlesTests.text) throws -> MacNoteTextView {
        editors?.close()
        let vault = Vault(root: root), path = "Made up \(UUID().uuidString).md"
        try text.write(to: vault.url(for: path), atomically: true, encoding: .utf8)
        let opened = NoteEditors([EditorSession(path: path, vault: vault)]), view = opened.views[0]
        editors = opened
        // On a page that scrolls, as in the app: what is in sight is laid out.
        let page = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        view.removeFromSuperview()
        page.documentView = view
        opened.window.contentView?.addSubview(page)
        opened.window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        opened.window.orderBack(nil)
        XCTAssertTrue(opened.window.makeFirstResponder(view))
        for _ in 0..<5 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return view
    }

    private func put(_ caret: String, in view: MacNoteTextView) {
        view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: caret).location, length: 0))
        RunLoop.main.run(until: Date())
    }

    /// What follows the caret.
    private func after(_ view: MacNoteTextView) -> String { String((view.string as NSString).substring(from: view.selectedRange().location).prefix(4)) }

    /// The words of a column, from the header down.
    private func column(_ index: Int, of view: MacNoteTextView) throws -> [String] {
        let text = view.string as NSString, table = try XCTUnwrap(TableText(at: text.range(of: "|").location, in: text))
        return [table.words(row: 0, column: index)] + table.bodyRows.map { table.words(row: $0, column: index) }
    }

    /// The middle of `words` on the page.
    private func place(of words: String, in view: MacNoteTextView) throws -> NSPoint {
        let box = try XCTUnwrap(view.glyphRect(for: (view.string as NSString).range(of: words)))
        return NSPoint(x: box.midX, y: box.midY)
    }

    private func shown(_ kind: TableHandle.Kind, in view: MacNoteTextView) -> TableHandle? {
        view.tableHandles?.views.compactMap { $0 as? TableHandle }.first { $0.kind == kind }
    }

    /// The handle that shows with the pointer over `words`.
    private func handle(_ kind: TableHandle.Kind, over words: String, in view: MacNoteTextView) throws -> TableHandle {
        // The pointer comes back a frame after an edit.
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        view.placeTableHandles(at: try place(of: words, in: view))
        return try XCTUnwrap(shown(kind, in: view), "\(kind) over \(words)")
    }

    private func event(_ type: NSEvent.EventType, _ point: NSPoint, in view: MacNoteTextView) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: XCTUnwrap(view.window).windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    /// Presses `handle` in its middle, takes it through `moves` and lets go.
    private func pull(_ handle: TableHandle, by moves: [CGSize], in view: MacNoteTextView, escaping: Bool = false) throws {
        let start = NSPoint(x: handle.frame.midX, y: handle.frame.midY)
        for move in moves { NSApp.postEvent(try event(.leftMouseDragged, NSPoint(x: start.x + move.width, y: start.y + move.height), in: view), atStart: false) }
        if escaping {
            NSApp.postEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: XCTUnwrap(view.window).windowNumber,
                                                          context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)), atStart: false)
        } else {
            let end = moves.last ?? .zero
            NSApp.postEvent(try event(.leftMouseUp, NSPoint(x: start.x + end.width, y: start.y + end.height), in: view), atStart: false)
        }
        handle.mouseDown(with: try event(.leftMouseDown, start, in: view))
        RunLoop.main.run(until: Date())
    }

    // MARK: Handles

    func testTheHandlesStandByTheCellUnderThePointer() throws {
        let view = try opened()
        view.placeTableHandles(at: try place(of: "Under it", in: view))
        XCTAssertTrue(view.tableHandles?.views.isEmpty ?? true, "none away from a table")
        let column = try handle(.column, over: "Uses", in: view), corner = try handle(.corner, over: "Uses", in: view)
        XCTAssertEqual(column.label, "Column Uses")
        let words = try place(of: "Uses", in: view), rake = try place(of: "rake", in: view)
        XCTAssertGreaterThan(column.frame.midX, words.x - 1, "over its column")
        XCTAssertLessThan(column.frame.maxY, words.y)
        XCTAssertGreaterThan(corner.frame.midY, try place(of: "hoe", in: view).y)
        XCTAssertNil(shown(.row, in: view), "the header stays first")
        let row = try handle(.row, over: "rake", in: view)
        XCTAssertEqual(row.frame.midY, rake.y, accuracy: 3)
        XCTAssertLessThan(row.frame.midX, rake.x)
        view.placeTableHandles(at: NSPoint(x: rake.x, y: rake.y + 400))
        XCTAssertEqual(view.tableHandles?.views.count, 0)
    }

    func testAClickSortsAndAnotherTurnsItAround() throws {
        let view = try opened()
        put("can", in: view)
        try handle(.sort, over: "Uses", in: view).onClick?()
        XCTAssertEqual(try column(1, of: view), ["Uses", "2", "9", "10"])
        XCTAssertEqual(try column(0, of: view), ["Tool", "hoe", "can", "rake"])
        XCTAssertEqual(after(view), "can ", "the caret goes with its words")
        let again = try handle(.sort, over: "Uses", in: view)
        XCTAssertEqual(again.isAscending, true)
        XCTAssertNil(try handle(.sort, over: "Tool", in: view).isAscending)
        try handle(.sort, over: "Uses", in: view).onClick?()
        XCTAssertEqual(try column(1, of: view), ["Uses", "10", "9", "2"])
        view.undoManager?.undo()
        view.undoManager?.undo()
        XCTAssertEqual(view.string, Self.text)
    }

    /// Numbers hang from the right: their header's last letters stay in sight.
    func testTheSortMarkLeavesTheHeadersWordsInSight() throws {
        let view = try opened("| Month | Baskets |\n|---|--:|\n| May | 10 |\n| June | 9 |\n\nUnder it")
        for name in ["Month", "Baskets"] {
            let mark = try handle(.sort, over: name, in: view)
            let words = try XCTUnwrap(view.glyphRect(for: (view.string as NSString).range(of: name)))
            XCTAssertFalse(mark.frame.intersects(words), "\(name): \(mark.frame) over \(words)")
        }
    }

    func testTheBarsAddWhereToWrite() throws {
        let view = try opened()
        try handle(.addRow, over: "hoe", in: view).onClick?()
        XCTAssertEqual(try column(0, of: view), ["Tool", "rake", "can", "hoe", ""])
        view.insertText("spade", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(try column(0, of: view).last, "spade")
        try handle(.addColumn, over: "Uses", in: view).onClick?()
        XCTAssertEqual(try column(2, of: view), ["Column 3", "", "", "", ""])
        XCTAssertEqual(after(view), "Colu")
    }

    func testTheCornerGrowsTheTableInOneUndoAndStopsAtWords() throws {
        let view = try opened()
        put("can", in: view)
        let corner = try handle(.corner, over: "Uses", in: view)
        try pull(corner, by: [CGSize(width: 60, height: 20), CGSize(width: 110, height: 50), CGSize(width: 200, height: 90)], in: view)
        XCTAssertEqual(try column(0, of: view).count, 6, view.string)
        XCTAssertEqual(try column(3, of: view).first, "Column 4")
        XCTAssertEqual(after(view), "can ")
        view.undoManager?.undo()
        XCTAssertEqual(view.string, Self.text, "all of the pull is one step")
        try pull(try handle(.corner, over: "Uses", in: view), by: [CGSize(width: -300, height: -300)], in: view)
        XCTAssertEqual(view.string, Self.text, "words are never pulled away")
    }

    func testEscapeTakesAPullBack() throws {
        let view = try opened()
        try pull(try handle(.corner, over: "Uses", in: view), by: [CGSize(width: 110, height: 80)], in: view, escaping: true)
        XCTAssertEqual(view.string, Self.text)
        try pull(try handle(.row, over: "rake", in: view), by: [CGSize(width: 0, height: 80)], in: view, escaping: true)
        XCTAssertEqual(view.string, Self.text)
    }

    func testARowAndAColumnAreDraggedToTheirPlace() throws {
        let view = try opened(), rake = try place(of: "rake", in: view), hoe = try place(of: "hoe", in: view)
        try pull(try handle(.row, over: "rake", in: view), by: [CGSize(width: 0, height: 20), CGSize(width: 0, height: hoe.y - rake.y + 16)], in: view)
        XCTAssertEqual(try column(0, of: view), ["Tool", "can", "hoe", "rake"])
        try pull(try handle(.row, over: "rake", in: view), by: [CGSize(width: 0, height: -400)], in: view)
        XCTAssertEqual(try column(0, of: view), ["Tool", "rake", "can", "hoe"], "never over the header")
        try pull(try handle(.column, over: "Tool", in: view), by: [CGSize(width: 500, height: 0)], in: view)
        XCTAssertEqual(try column(0, of: view).first, "Uses")
        for _ in 0..<3 { view.undoManager?.undo() }
        XCTAssertEqual(view.string, Self.text)
    }

    // MARK: Keys and menu

    func testKeysMoveTheRowAndTheColumnWithTheCaret() throws {
        let view = try opened(), session = try XCTUnwrap(view.session)
        view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "rake").location + 2, length: 0))
        XCTAssertTrue(session.moveBlock(up: false))
        XCTAssertEqual(try column(0, of: view), ["Tool", "can", "rake", "hoe"])
        XCTAssertEqual(after(view), "ke |", "the caret keeps its letter")
        XCTAssertEqual(session.moveTableColumn(left: true), false, "it is the first")
        XCTAssertEqual(session.moveTableColumn(left: false), true)
        XCTAssertEqual(try column(1, of: view), ["Tool", "can", "rake", "hoe"])
        XCTAssertEqual(after(view), "ke |")
        put("Under", in: view)
        XCTAssertNil(session.moveTableColumn(left: true), "elsewhere the keys are the text's")
    }

    func testTheMenuOffersWhatTheCellCanDo() throws {
        let view = try opened(), session = try XCTUnwrap(view.session)
        let titles = { (words: String) in session.tableActions(at: (view.string as NSString).range(of: words).location).map(\.title) }
        XCTAssertTrue(titles("Under").isEmpty)
        XCTAssertFalse(titles("Tool").contains("Delete row"))
        XCTAssertTrue(titles("rake").contains("Delete row"))
        XCTAssertTrue(titles("rake").contains("Align column"))
    }

    func testAChangeLeavesTheCaretInTheTextAroundTheTable() throws {
        let view = try opened(), session = try XCTUnwrap(view.session)
        put("Under", in: view)
        XCTAssertTrue(session.edit(.deleteRow, at: (view.string as NSString).range(of: "rake").location))
        XCTAssertEqual(after(view), "Unde")
        put("can", in: view)
        XCTAssertTrue(session.edit(.deleteRow, at: view.selectedRange().location))
        XCTAssertEqual(after(view), "hoe ", "its own row went: the one in its place")
    }

    func testATypedPipeIsALetterOfTheCell() throws {
        let view = try opened()
        view.setSelectedRange(NSRange(location: NSMaxRange((view.string as NSString).range(of: "rake")), length: 0))
        view.insertText("|", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(view.string.contains("| rake\\| | 10 |"), view.string)
    }
}
