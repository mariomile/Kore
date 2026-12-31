import AppKit
import XCTest
@testable import Kore_Native

/// The edges of a block on the real editor: what a key or a press beside a
/// divider, a link's card, a picture or a code block may never do to the note.
/// `‸` is the caret and `⟦ ⟧` a selection, as in the shared table of the keys.
@MainActor
final class EditorEdgesTests: XCTestCase {
    private enum Key {
        case up, down, left, right, paragraphUp, paragraphDown, back, delete, deleteLine, enter, lineBreak, escape, all, undo, type(String)
    }

    private struct Case {
        let name: String, start: String, keys: [Key], expect: String

        init(_ name: String, _ start: String, _ keys: Key..., gives expect: String) {
            (self.name, self.start, self.keys, self.expect) = (name, start, keys, expect)
        }
    }

    private var root: URL!
    private var editors: NoteEditors?

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-editor-edges-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        editors?.close()
        editors = nil
        try? FileManager.default.removeItem(at: root)
    }

    func testADividerIsTakenWhole() throws {
        let note = "above\n\n---\n\nbelow"
        try run([
            Case("→ onto it", "above‸\n\n---\n\nbelow", .right, gives: "above\n\n⟦---\n⟧\nbelow"),
            Case("↓ onto it", "above‸\n\n---\n\nbelow", .down, gives: "above\n\n⟦---\n⟧\nbelow"),
            Case("→ past it", "above‸\n\n---\n\nbelow", .right, .right, gives: "above\n\n---\n\n‸below"),
            Case("← back to the words over it", "above\n\n---\n\n‸below", .left, .left, gives: "above‸\n\n---\n\nbelow"),
            Case("↓ and ↑ keep the column", "above‸\n\n---\n\nbelow", .down, .down, .up, .up, gives: "above‸\n\n---\n\nbelow"),
            Case("Backspace under it", "above\n\n---\n\n‸below", .back, gives: "above\n\n⟦---\n⟧\nbelow"),
            Case("Delete over it", "above‸\n\n---\n\nbelow", .delete, gives: "above\n\n⟦---\n⟧\nbelow"),
            Case("letters on it", "above‸\n\n---\n\nbelow", .down, .type("x"), gives: "above\n\n---\n\nx‸\n\nbelow"),
            Case("letters after one just typed", "above\n\n--‸", .type("-"), .type("x"), gives: "above\n\n---\nx‸"),
            Case("letters after three stars", "above\n\n***‸", .type("b"), gives: "above\n\n***b‸"),
            Case("letters after a divider of stars", "above\n\n* * *‸", .type("b"), gives: "above\n\n* * *\n\nb‸"),
            Case("Return on it", "above‸\n\n---", .down, .enter, gives: "above\n\n---\n‸"),
            Case("⇧Return on it", "above‸\n\n---", .down, .lineBreak, gives: "above\n\n---\n‸"),
            Case("Esc on it", "above‸\n\n---\n\nbelow", .down, .escape, gives: "above\n\n---\n\n‸below"),
        ])
        let view = try open(note.replacingOccurrences(of: "below", with: "‸below"))
        press([.back, .back], in: view)
        XCTAssertFalse(view.string.contains("---"), "a second Backspace takes it: \(view.string.debugDescription)")
        XCTAssertTrue(view.string.hasPrefix("above\n") && view.string.hasSuffix("below"), view.string.debugDescription)
        press([.undo], in: view)
        XCTAssertEqual(NoteKeyCase.mark(view.string, view.selectedRange()), "above\n\n⟦---\n⟧\nbelow", "and Undo gives it back, selected")
    }

    /// Out of a table's last cell too.
    func testTheArrowsLeaveATableOntoADivider() throws {
        let table = "| a | b |\n|---|---|\n| c | d |"
        try run([
            Case("→", String(table.dropLast(2)) + "‸ |\n\n---\n\nbelow", .right, gives: table + "\n\n⟦---\n⟧\nbelow"),
            Case("←", "above\n\n---\n\n| ‸" + table.dropFirst(2), .left, gives: "above\n\n⟦---\n⟧\n" + table),
            Case("→ off the header", "| a | b‸" + table.dropFirst(7), .right, gives: table.replacingOccurrences(of: "c", with: "‸c")),
        ])
    }

    func testALinksCardIsTakenWhole() throws {
        let card = "https://example.com/page"
        let view = try open("above‸\n\n\(card)\n\nbelow")
        guard view.textStorage?.attribute(.macCard, at: 7, effectiveRange: nil) != nil else { throw XCTSkip("link cards are off here") }
        press([.down], in: view)
        XCTAssertEqual(NoteKeyCase.mark(view.string, view.selectedRange()), "above\n\n⟦\(card)\n⟧\nbelow")
        press([.type("x")], in: view)
        XCTAssertEqual(NoteKeyCase.mark(view.string, view.selectedRange()), "above\n\n\(card)\n\nx‸\n\nbelow", "the address stays what it was")
    }

    func testTheCaretStaysOutOfTheLineThatClosesCode() throws {
        try run([
            Case("→ past it", "```\nx‸\n```\n\nafter", .right, gives: "```\nx\n```\n\n‸after"),
            Case("← to the code", "```\nx\n```\n\n‸after", .left, gives: "```\nx‸\n```\n\nafter"),
            Case("letters after the note's last block", "```\nx‸\n```", .right, .type("y"), gives: "```\nx\n```\ny‸"),
            Case("Backspace there", "```\nx‸\n```", .right, .back, gives: "```\nx‸\n```"),
        ])
    }

    func testAPictureIsTakenWholeByEveryArrow() throws {
        let two = "one\n\n![[a.png]]![[b.png]]\n\ntwo"
        try run([
            Case("↓ onto it", "one‸\n\n![[a.png]]\n\ntwo", .down, gives: "one\n\n⟦![[a.png]]⟧\n\ntwo"),
            Case("↓ past it, ↑ back, in the column", "one‸\n\n![[a.png]]\n\ntwo", .down, .down, .up, .up, gives: "one‸\n\n![[a.png]]\n\ntwo"),
            Case("→ and ← past it", "one‸\n\n![[a.png]]\n\ntwo", .right, .right, .left, gives: "one\n\n⟦![[a.png]]⟧\n\ntwo"),
            Case("one after the other", two.replacingOccurrences(of: "one", with: "one‸"), .down, .down, gives: "one\n\n![[a.png]]⟦![[b.png]]⟧\n\ntwo"),
            Case("and back up", two.replacingOccurrences(of: "two", with: "‸two"), .up, .up, gives: "one\n\n⟦![[a.png]]⟧![[b.png]]\n\ntwo"),
            Case("⌥↓ onto it stays on it", "one‸\n\n![[a.png]]\n\ntwo", .paragraphDown, gives: "one\n\n⟦![[a.png]]⟧\n\ntwo"),
        ])
    }

    func testACardInThePageIsTakenWhole() throws {
        for card in ["```mermaid\ngraph TD\nA-->B\n```", "```math\nx^2\n```", "![[Another note]]"] {
            try run([
                Case("↓ onto \(card)", "one‸\n\n\(card)\n\ntwo", .down, gives: "one\n\n⟦\(card)\n⟧\ntwo"),
                Case("↓ past \(card)", "one‸\n\n\(card)\n\ntwo", .down, .down, gives: "one\n\n\(card)\n\ntwo‸"),
                Case("↑ onto \(card)", "one\n\n\(card)\n\ntwo‸", .up, gives: "one\n\n⟦\(card)\n⟧\ntwo"),
                Case("← onto \(card)", "one\n\n\(card)\n\n‸two", .left, gives: "one\n\n⟦\(card)\n⟧\ntwo"),
                Case("letters on \(card)", "one‸\n\n\(card)\n\ntwo", .down, .type("x"), gives: "one\n\n\(card)\n\nx‸\n\ntwo"),
                Case("Esc on \(card)", "one‸\n\n\(card)\n\ntwo", .down, .escape, gives: "one\n\n\(card)\n\n‸two"),
                Case("Backspace under \(card)", "one\n\n\(card)\n\n‸two", .back, gives: "one\n\n⟦\(card)\n⟧\ntwo"),
            ])
        }
        try run([
            Case("Return opens a diagram", "one‸\n\n```mermaid\ngraph TD\n```\n\ntwo", .down, .enter, gives: "one\n\n```mermaid\n‸graph TD\n```\n\ntwo"),
            Case("a link's fence too", "one‸\n\n```embed\nhttps://example.com/page\n```\n\ntwo", .down, .enter, gives: "one\n\n```embed\n‸https://example.com/page\n```\n\ntwo"),
            Case("and a note's line", "one‸\n\n![[Another note]]\n\ntwo", .down, .enter, gives: "one\n\n![[Another note]]‸\n\ntwo"),
        ])
    }

    func testUpAndDownPassWhatIsOutOfSight() throws {
        try run([
            Case("the room between blocks", "on‸e\n\ntwo\n\nthree", .down, .down, gives: "one\n\ntwo\n\nthr‸ee"),
            Case("an empty line of its own is a place", "one‸\n\n\n\ntwo", .down, gives: "one\n\n‸\n\ntwo"),
            Case("the end of code", "```\nx‸\n```\n\nafter", .down, .up, gives: "```\nx‸\n```\n\nafter"),
            Case("a table's dashes", "| a‸ | b |\n| --- | --- |\n| c | d |", .down, gives: "| a | b |\n| --- | --- |\n| c‸ | d |"),
            Case("and back up", "one\n\n| a | b |\n| --- | --- |\n| c | d‸ |\n\ntwo", .up, .up, .down, gives: "one\n\n| a | b‸ |\n| --- | --- |\n| c | d |\n\ntwo"),
            Case("the note's last line", "one\n\ntw‸o", .down, gives: "one\n\ntwo‸"),
            Case("Esc past two dividers", "one‸\n\n---\n\n---\n\ntwo", .down, .escape, gives: "one\n\n---\n\n---\n\n‸two"),
        ])
    }

    /// An accent or a word of an input method is composed on the line under, too.
    func testAComposedWordStaysOffTheDividerAndTheCode() throws {
        for start in ["above\n\n---‸", "above\n\n```\nx\n```‸"] {
            let view = try open(start), nowhere = NSRange(location: NSNotFound, length: 0)
            view.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: nowhere)
            view.insertText("é", replacementRange: nowhere)
            RunLoop.main.run(until: Date())
            XCTAssertEqual(NoteKeyCase.mark(view.string, view.selectedRange()), start.dropLast() + "\né‸")
        }
    }

    func testAMarkerOrAMarkIsNeverLeftBehind() throws {
        try run([
            Case("⌘⌫ keeps the bullet", "- one two‸", .deleteLine, gives: "- ‸"),
            Case("⌘⌫ keeps the box", "- [ ] one‸ two", .deleteLine, gives: "- [ ] ‸ two"),
        ])
        for (start, expect) in [("some wo‸rds", "some **wo‸rds**"), ("some words‸", "some words**‸**"), ("**foo**ba‸r", "**fooba‸r**")] {
            let view = try open(start)
            view.mark(.bold)
            XCTAssertEqual(NoteKeyCase.mark(view.string, view.selectedRange()), expect, start)
        }
    }

    /// AppKit's word is the one beside the marks out of sight, and may take them.
    func testADoubleClickTakesWordsAndNoMarker() throws {
        for (note, pressed, taken) in [("- alpha beta", "- alpha", "alpha"), ("- [ ] alpha beta", "[ ] alpha", "alpha"), ("# Title here", "# Title", "Title"),
                                       ("a **bold** b", "bold", "bold"), ("a **bold** b", "**bold", "bold"), ("a **bold** b", "**bold**", "bold")] {
            let view = try open(note + "\n\nend‸"), text = view.string as NSString
            XCTAssertEqual(text.substring(with: view.wordsPressed(text.range(of: pressed))), taken, "\(pressed) in \(note)")
        }
    }

    func testEscapeAndReturnGoBackIntoTheBlock() throws {
        try run([
            Case("Esc twice", "one\n\ntw‸o\n\nthree", .escape, .escape, gives: "one\n\ntw‸o\n\nthree"),
            Case("Esc and Return", "one\n\ntw‸o\n\nthree", .escape, .enter, gives: "one\n\ntw‸o\n\nthree"),
            Case("Esc lets words go", "one ⟦two⟧ three", .escape, gives: "one two‸ three"),
        ])
    }

    func testOptionArrowsGoByParagraph() throws {
        try run([
            Case("⌥↑", "one\n\ntw‸o", .paragraphUp, .paragraphUp, gives: "‸one\n\ntwo"),
            Case("⌥↓", "on‸e\n\ntwo", .paragraphDown, .paragraphDown, gives: "one\n\ntwo‸"),
        ])
    }

    func testSelectAllTakesTheBlockFirst() throws {
        try run([
            Case("words", "one\n\ntw‸o\n\nthree", .all, gives: "one\n\n⟦two⟧\n\nthree"),
            Case("then the note", "one\n\ntw‸o\n\nthree", .all, .all, gives: "⟦one\n\ntwo\n\nthree⟧"),
            Case("not the bullet", "- one\n- tw‸o", .all, gives: "- one\n- ⟦two⟧"),
            Case("code", "a\n\n```\nx\ny‸\n```\n\nb", .all, gives: "a\n\n```\n⟦x\ny⟧\n```\n\nb"),
            Case("a cell", "| a | b |\n|---|---|\n| on‸e | 2 |", .all, gives: "| a | b |\n|---|---|\n| ⟦one⟧ | 2 |"),
            Case("an empty line", "one\n\n‸", .all, gives: "⟦one\n\n⟧"),
        ])
    }

    func testTheRestOfAClosedLinkGoesWithTheNamePicked() {
        func rest(_ marked: String) -> String? {
            let (text, caret) = NoteKeyCase.parse(marked)
            return MacLinkCompleter.rest(ofLinkFrom: caret.location, in: text as NSString).map { (text as NSString).substring(with: $0) }
        }
        XCTAssertEqual(rest("see [[Har‸bour plan]] now"), "bour plan]]")
        XCTAssertEqual(rest("see [[Har‸bour|the plan]]"), "bour|the plan]]")
        XCTAssertEqual(rest("see [[Har‸]]"), "]]")
        XCTAssertNil(rest("see [[Har‸ and [[Tide]]"), "the next link is another one")
        XCTAssertNil(rest("see [[Har‸ and\n[[Tide]]"))
        for (written, kept) in [("bour plan]]", ""), ("bour|the plan]]", "|the plan"), ("bour#Plan]]", "#Plan"), ("bour#Plan|it]]", "#Plan|it")] {
            XCTAssertEqual(MacLinkCompleter.shownAs(NSRange(location: 0, length: (written as NSString).length), in: written as NSString), kept)
        }
    }

    // MARK: Keys

    private func run(_ cases: [Case]) throws {
        for row in cases {
            let view = try open(row.start)
            press(row.keys, in: view)
            XCTAssertEqual(NoteKeyCase.mark(view.string, view.selectedRange()), row.expect, row.name)
        }
    }

    private func open(_ marked: String) throws -> MacNoteTextView {
        editors?.close()
        let (text, selection) = NoteKeyCase.parse(marked), vault = Vault(root: root), path = "Made up \(UUID().uuidString).md"
        try text.write(to: vault.url(for: path), atomically: true, encoding: .utf8)
        let opened = NoteEditors([EditorSession(path: path, vault: vault)]), view = opened.views[0]
        editors = opened
        XCTAssertTrue(opened.window.makeFirstResponder(view))
        settle(view)
        view.setSelectedRange(selection)
        return view
    }

    /// The column takes its place in the window over a few turns, and an arrow
    /// or a press before that is measured from where it was.
    private func settle(_ view: MacNoteTextView) {
        var last: CGFloat?
        for _ in 0..<25 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            let place = view.glyphRect(for: NSRange(location: 0, length: 0))?.minX
            if place != nil, place == last { return }
            last = place
        }
    }

    private func press(_ keys: [Key], in view: MacNoteTextView) {
        for key in keys {
            for command in commands(of: key) { view.doCommand(by: command) }
            switch key {
            case .type(let words): for letter in words { view.insertText(String(letter), replacementRange: NSRange(location: NSNotFound, length: 0)) }
            case .all: view.selectAll(nil)
            case .undo: view.undoManager?.undo()
            default: break
            }
            // The turn AppKit gives a key, so each is its own undo step.
            RunLoop.main.run(until: Date())
        }
    }

    private func commands(of key: Key) -> [Selector] {
        switch key {
        case .up: [#selector(NSResponder.moveUp(_:))]
        case .down: [#selector(NSResponder.moveDown(_:))]
        case .left: [#selector(NSResponder.moveLeft(_:))]
        case .right: [#selector(NSResponder.moveRight(_:))]
        case .paragraphUp: [#selector(NSResponder.moveBackward(_:)), #selector(NSResponder.moveToBeginningOfParagraph(_:))]
        case .paragraphDown: [#selector(NSResponder.moveForward(_:)), #selector(NSResponder.moveToEndOfParagraph(_:))]
        case .back: [#selector(NSResponder.deleteBackward(_:))]
        case .delete: [#selector(NSResponder.deleteForward(_:))]
        case .deleteLine: [#selector(NSResponder.deleteToBeginningOfLine(_:))]
        case .enter: [#selector(NSResponder.insertNewline(_:))]
        case .lineBreak: [#selector(NSResponder.insertLineBreak(_:))]
        case .escape: [#selector(NSResponder.cancelOperation(_:))]
        case .all, .undo, .type: []
        }
    }
}
