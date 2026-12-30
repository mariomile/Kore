import AppKit
import XCTest
@testable import Kore_Native

/// The note of a page that comes on screen has the keys, whichever comes
/// first: the page, its note, or the end of what covers them.
@MainActor final class PageArrivalTests: XCTestCase {
    private let pane = UUID()
    private var kept: [AnyObject] = []

    override func tearDown() async throws { kept = [] }

    /// A note loaded and styled as its page loads it.
    private func open(_ text: String) throws -> MacNoteTextView {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("page-arrival-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        try text.write(to: vault.url(for: "Note.md"), atomically: true, encoding: .utf8)
        let session = EditorSession(path: "Note.md", vault: vault)
        let view = MacNoteTextView(usingTextLayoutManager: true)
        view.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        view.allowsUndo = true
        view.delegate = session
        view.textStorage?.delegate = session.styler
        session.textView = view
        session.load()
        kept.append(session)
        return view
    }

    /// The panes' area, and beside it a field, as the palette's.
    private func stage() -> (area: PaneArea, field: NSTextField, window: NSWindow) {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let area = PaneArea(frame: content.frame), field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        let window = NSWindow(contentRect: content.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = content
        content.addSubview(area)
        content.addSubview(field)
        kept.append(window)
        return (area, field, window)
    }

    private func show(_ content: NSView, in area: PaneArea) {
        let box = PaneBox(content: content, pane: pane)
        area.addSubview(box)
        area.place([pane: box], tree: nil, focus: pane)
    }

    func testANotePickedInThePaletteHasTheKeysOnceItIsGone() throws {
        let orders: [(name: String, steps: (PaneArea, MacNoteTextView, () -> Void) -> Void)] = [
            ("the palette goes last", { area, note, leave in area.pageArrived(in: self.pane); area.noteArrived(note); leave() }),
            ("the note comes last", { area, note, leave in area.pageArrived(in: self.pane); leave(); area.noteArrived(note) }),
            ("the palette goes first", { area, note, leave in leave(); area.pageArrived(in: self.pane); area.noteArrived(note) }),
        ]
        for (name, steps) in orders {
            let (area, field, window) = stage(), note = try open("# Launch plan\n\nBody")
            show(note, in: area)
            area.holdKeys(true)
            window.makeFirstResponder(field)
            steps(area, note) {
                XCTAssertFalse(window.firstResponder === note, "\(name): never under the palette")
                area.holdKeys(false)
            }
            XCTAssertTrue(window.firstResponder === note, "\(name): the note has the keys")
            XCTAssertEqual(note.selectedRange(), NSRange(location: 13, length: 0), "\(name): after its title")
        }
    }

    func testAFieldOfThePageKeepsTheKeysItTook() throws {
        let (area, _, window) = stage(), note = try open("# Launch plan"), page = NSView(), field = NSTextView()
        page.addSubview(note)
        page.addSubview(field)
        show(page, in: area)
        area.pageArrived(in: pane)
        window.makeFirstResponder(field)
        area.noteArrived(note)
        XCTAssertTrue(window.firstResponder === field)
    }

    /// The app opened on it, or it followed its note to a new path: nobody went to it.
    func testAPageNobodyWentToTakesNoKeys() throws {
        let (area, _, window) = stage(), note = try open("# Launch plan")
        show(note, in: area)
        area.noteArrived(note)
        XCTAssertFalse(window.firstResponder === note)
    }

    func testTheCaretOfANoteOpenedNow() throws {
        let places: [(marked: String, why: String)] = [
            ("# Launch plan^\n\nBody", "after the title"),
            ("---\ntags: [a]\n---\n# Launch plan^\n\nBody", "after the title, under the properties"),
            ("# ^", "a new note's title, past its hidden mark"),
            ("^Body\n\nMore", "no title: the first words"),
            ("\n\n- [ ] ^Call Ada", "no title: the first words, past blank lines and the box"),
            ("```collection\ntag: project\n```\n\n^After the view", "no title: past a card"),
            ("---\ntags: [a]\n---\n^", "only properties"),
        ]
        for (marked, why) in places {
            let caret = (marked as NSString).range(of: "^").location
            let note = try open(marked.replacingOccurrences(of: "^", with: ""))
            XCTAssertEqual(note.arrivalCaret, NSRange(location: caret, length: 0), "\(why): \(marked.debugDescription)")
        }
        XCTAssertNil(try open("```collection\ntag: project\n```").arrivalCaret, "a card alone keeps its look")
        let left = try open("# Launch plan\n\nBody")
        left.setSelectedRange(NSRange(location: 17, length: 0))
        XCTAssertEqual(left.arrivalCaret, NSRange(location: 17, length: 0), "where it was left")
    }

    /// A card's change undone or made again never opens its code under the
    /// caret: the note has the keys as it opens.
    func testACardsChangeUndoneLeavesTheCaretWhereItWas() throws {
        let fence = "```collection\ntag: project\n```", board = "```collection\ntag: project\nview: board\n```"
        for (text, caret) in [("# Plan\n\n\(fence)\n\nAfter\n", 6), ("\(fence)\n\nAfter\n", 37)] {
            let (area, _, window) = stage(), note = try open(text)
            show(note, in: area)
            window.makeFirstResponder(note)
            note.setSelectedRange(NSRange(location: caret, length: 0))
            var card: EmbedActions?
            note.makeEmbed = { _, actions in card = actions; return NSView() }
            let at = (text as NSString).range(of: fence).location
            let block = try XCTUnwrap(note.textStorage?.attribute(.macEmbed, at: at, effectiveRange: nil) as? MacEmbedBlock)
            _ = note.embedView(for: block)
            let undo = try XCTUnwrap(note.undoManager), moved = caret > at ? caret + 12 : caret
            undo.groupsByEvent = false
            _ = try XCTUnwrap(card).write(board)
            XCTAssertEqual(note.string, text.replacingOccurrences(of: fence, with: board))
            for _ in 1...2 {
                XCTAssertEqual(note.selectedRange(), NSRange(location: moved, length: 0), "changed")
                undo.undo()
                XCTAssertEqual(note.string, text)
                XCTAssertEqual(note.selectedRange(), NSRange(location: caret, length: 0), "undone")
                undo.redo()
                XCTAssertEqual(note.string, text.replacingOccurrences(of: fence, with: board))
            }
        }
    }
}
