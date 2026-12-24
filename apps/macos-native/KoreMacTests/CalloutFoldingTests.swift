import AppKit
import XCTest
@testable import Kore_Native

/// A callout with a fold sign folds under its title, as on the iPhone and in
/// Tauri: `> [!note]-` starts shut. Which ones fold is `CalloutFoldTests`.
@MainActor final class CalloutFoldingTests: XCTestCase {
    private static let note = "Intro.\n\n> [!note]- Same\n> First body.\n\n> [!note]- Same\n> Second body.\n\n> [!tip]+ Open\n> Third body.\n\nAfter.\n"
    private let styler = MacMarkdownStyler()

    private func styled(_ note: String = note) -> NSTextStorage {
        styler.titleFromFirstHeading = false
        let storage = NSTextStorage(string: note)
        storage.delegate = styler
        styler.restyleAll(storage)
        return storage
    }

    private func hidden(_ storage: NSTextStorage, _ words: String) -> Bool {
        let at = (storage.string as NSString).range(of: words).location
        let style = storage.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle
        return (style?.maximumLineHeight ?? 0) > 0 && (style?.maximumLineHeight ?? 0) < 1
    }

    private func block(_ storage: NSTextStorage, _ words: String) -> MacBlock? {
        let text = storage.string as NSString
        let line = text.lineRange(for: text.range(of: words))
        return storage.attribute(.macBlock, at: line.location, effectiveRange: nil) as? MacBlock
    }

    func testTheSignHidesOrShowsTheBody() {
        let storage = styled()
        XCTAssertTrue(hidden(storage, "First body"))
        XCTAssertFalse(hidden(storage, "Third body"), "a + starts open")
        XCTAssertFalse(hidden(storage, "After."))
        let shut = block(storage, "[!note]- Same"), open = block(storage, "[!tip]+ Open")
        XCTAssertEqual(shut?.isShut, true)
        XCTAssertEqual(shut?.last, true, "shut, the title closes the block")
        XCTAssertEqual(open?.isShut, false)
        XCTAssertEqual(open?.last, false)
        XCTAssertNil(block(styled("> [!note] Plain\n> Body.\n"), "Plain")?.isShut, "no sign, no chevron")
        XCTAssertNil(block(styled("> [!note]- Alone\n"), "Alone")?.isShut, "nothing to fold")
    }

    func testEqualCalloutsFoldOnTheirOwn() throws {
        styler.toggledCallouts = ["callout:note:Same:1"]
        let storage = styled()
        XCTAssertTrue(hidden(storage, "First body"))
        XCTAssertFalse(hidden(storage, "Second body"))
    }

    func testTheCaretInTheBodyShowsIt() {
        let storage = styled(), text = storage.string as NSString
        styler.moveCaret(to: text.range(of: "First body").location, in: storage)
        XCTAssertFalse(hidden(storage, "First body"))
        XCTAssertEqual(block(storage, "[!note]- Same")?.isShut, false)
        styler.moveCaret(to: 0, in: storage)
        XCTAssertTrue(hidden(storage, "First body"), "and leaving it folds it again")
        XCTAssertEqual(block(storage, "[!note]- Same")?.isShut, true)
    }

    func testTypingTheSignFoldsAndRenamingKeepsTheFold() {
        let storage = styled("> [!note] Trip\n> One.\n> Two.\n\nAfter.\n")
        XCTAssertFalse(hidden(storage, "Two."))
        storage.replaceCharacters(in: NSRange(location: 9, length: 0), with: "-")
        XCTAssertTrue(hidden(storage, "Two."), "the sign folds it")
        styler.toggledCallouts = ["callout:note:Trip:0"]
        styler.restyleAll(storage)
        XCTAssertFalse(hidden(storage, "Two."))
        storage.replaceCharacters(in: (storage.string as NSString).range(of: "Trip"), with: "Travel")
        XCTAssertFalse(hidden(storage, "Two."), "a new title leaves it open")
        XCTAssertEqual(styler.toggledCallouts, ["callout:note:Travel:0"])
        storage.replaceCharacters(in: NSRange(location: 9, length: 1), with: "")
        XCTAssertNil(block(storage, "Travel")?.isShut, "without the sign it no longer folds")
    }

    /// What a deletion takes leaves nothing behind that hides other lines.
    func testDeletingACalloutLeavesTheRestAlone() {
        let list = (1...9).map { "- item \($0)\n" }.joined()
        let storage = styled(list + "\n> [!note]- T\n> Body.\n\nA paragraph after it.\n\nEnd.\n")
        let text = storage.string as NSString
        let from = text.range(of: "> [!note]").location
        storage.replaceCharacters(in: NSRange(location: from, length: NSMaxRange(text.range(of: "after it.\n\n")) - from), with: "")
        XCTAssertTrue(styler.calloutFolds.isEmpty)
        let seventh = (storage.string as NSString).range(of: "item 7").location
        styler.moveCaret(to: seventh, in: storage)
        styler.moveCaret(to: nil, in: storage)
        XCTAssertFalse(hidden(storage, "item 7"))
    }

    /// The first callout goes with the lines around it: once its range fell
    /// before the note's start.
    func testDeletingTheFirstOfTwoKeepsTheSecond() {
        let storage = styled("# Trip\n\n> [!note]- Packing\n> Tickets\n\n> [!tip]- Plan\n> Leave\n")
        styler.toggledCallouts = ["callout:note:Packing:0"]
        let text = storage.string as NSString
        let from = text.range(of: "> [!note]").location
        storage.replaceCharacters(in: NSRange(location: from, length: text.range(of: "> [!tip]").location - from), with: "")
        XCTAssertEqual(styler.calloutFolds.map(\.key), ["callout:tip:Plan:0"])
        XCTAssertTrue(hidden(storage, "Leave"))
        XCTAssertEqual(styler.toggledCallouts, ["callout:note:Packing:0"], "an undo finds the first as it was left")
    }

    /// A block moved past another (one edit over both) takes its fold along.
    func testMovingACalloutKeepsEachFold() {
        let first = "> [!note]- A\n> aaa\n", second = "> [!tip]- B\n> bbb\n"
        let storage = styled(first + "\n" + second)
        styler.toggledCallouts = ["callout:note:A:0"]
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: second + "\n" + first)
        XCTAssertFalse(hidden(storage, "aaa"))
        XCTAssertTrue(hidden(storage, "bbb"))
        XCTAssertEqual(styler.toggledCallouts, ["callout:note:A:0"])
    }

    /// Another device's shorter copy of the note replaces the text whole.
    func testAShorterNoteFromASyncIsSafe() {
        let storage = styled("Hi.\n\n> [!note]- T\n> One.\n> Two.\n\nLast words here for you.\n")
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: "Hi.\n\n> [!note]- T\n> One.\n> Two.\n")
        XCTAssertTrue(hidden(storage, "Two."))
        XCTAssertEqual(styler.calloutFolds.count, 1)
    }

    func testCodeIsNotACallout() {
        let storage = styled("```\n> [!note]- Sample\n> Code body.\n```\n")
        XCTAssertFalse(hidden(storage, "Code body"))
        XCTAssertTrue(styler.calloutFolds.isEmpty)
    }

    /// The whole path of a press: the fold turns, is remembered for the note,
    /// the caret leaves what it hides, and the file stays as it was.
    func testAPressFoldsRemembersAndMovesTheCaret() throws {
        let path = "Fold memory \(UUID().uuidString).md"
        defer { FoldMemory.write([], for: path) }
        let session = EditorSession(path: path, vault: Vault(root: FileManager.default.temporaryDirectory))
        let view = MacNoteTextView(usingTextLayoutManager: true)
        view.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        session.textView = view
        view.textStorage?.delegate = session.styler
        view.string = Self.note
        let storage = try XCTUnwrap(view.textStorage), text = Self.note as NSString
        let head = text.range(of: "> [!tip]+ Open").location
        view.setSelectedRange(NSRange(location: text.range(of: "Third body").location, length: 0))
        XCTAssertTrue(session.foldCallout(at: head, open: nil))
        XCTAssertTrue(hidden(storage, "Third body"))
        XCTAssertEqual(view.selectedRange().location, NSMaxRange(text.range(of: "> [!tip]+ Open")))
        XCTAssertEqual(FoldMemory.read(path), ["callout:tip:Open:0"])
        XCTAssertFalse(session.foldCallout(at: head, open: false), "already shut")
        XCTAssertTrue(session.foldCallout(at: head, open: true))
        XCTAssertFalse(hidden(storage, "Third body"))
        XCTAssertEqual(FoldMemory.read(path), [])
        XCTAssertFalse(session.foldCallout(at: 0, open: nil), "a plain line has nothing to fold")
        XCTAssertEqual(view.string, Self.note)
    }
}
