import AppKit
import XCTest
@testable import Kore_Native

/// Obsidian's marks as Kore reads them (NoteMarks, shared with the iPhone):
/// a task's state by its box's mark, `%%comments%%` out of sight, `[^1]`
/// footnotes as small numbers with their words on hover.
@MainActor final class NoteMarksTests: XCTestCase {
    private func styled(_ text: String) -> (MacMarkdownStyler, NSTextStorage) {
        let styler = MacMarkdownStyler()
        let storage = NSTextStorage()
        storage.delegate = styler
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: text)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        return (styler, storage)
    }

    private func at(_ storage: NSTextStorage, _ needle: String) -> Int { (storage.string as NSString).range(of: needle).location }

    // MARK: Tasks

    func testEachBoxMarkIsItsState() {
        let cases: [(String, NoteMarks.TaskState)] = [("- [ ] a", .todo), ("- [x] a", .done), ("- [X] a", .done), ("- [/] a", .progress), ("- [-] a", .cancelled), ("- [>] a", .deferred)]
        for (raw, state) in cases {
            XCTAssertEqual(ListItem.parse(raw)?.kind, .task(state), raw)
            XCTAssertEqual(ListItem.parse(raw)?.markerLength, 6, raw)
        }
        XCTAssertEqual(ListItem.parse("- [?] a")?.kind, .bullet, "an unknown mark is a bullet's words")
    }

    func testAClickOnABoxClosesAnOpenTaskAndOpensAClosedOne() {
        XCTAssertEqual(NoteMarks.TaskState.todo.toggled, .done)
        XCTAssertEqual(NoteMarks.TaskState.progress.toggled, .done)
        XCTAssertEqual(NoteMarks.TaskState.deferred.toggled, .done)
        XCTAssertEqual(NoteMarks.TaskState.done.toggled, .todo)
        XCTAssertEqual(NoteMarks.TaskState.cancelled.toggled, .todo)
    }

    func testReturnAfterAnyTaskStartsAnOpenOne() {
        for mark in ["x", "/", "-", ">"] { XCTAssertEqual(NoteMarks.openMarker("  - [\(mark)] "), "  - [ ] ") }
    }

    func testACancelledTaskIsStruckAndMutedAndADeferredOneIsNot() {
        let (_, storage) = styled("# T\n\n- [-] Launch on Product Hunt\n- [>] Video demo\n\nEnd.\n")
        XCTAssertNotNil(storage.attribute(.strikethroughStyle, at: at(storage, "Launch"), effectiveRange: nil))
        XCTAssertNil(storage.attribute(.strikethroughStyle, at: at(storage, "Video"), effectiveRange: nil))
        let marker = storage.attribute(.macMarker, at: at(storage, "- [>]"), effectiveRange: nil) as? MacListMarker
        XCTAssertEqual(marker?.kind, .task(.deferred))
        XCTAssertNotNil(storage.attribute(.macTask, at: at(storage, "- [>]"), effectiveRange: nil), "the deferred box takes a click")
    }

    // MARK: Comments

    func testACommentIsHiddenAndShowsOnTheCaretsLine() {
        let (styler, storage) = styled("# C\n\nNext steps. %%ask Mario about the budget%% Then ship.\n\n%%a whole line%%\n\nEnd.\n")
        let inline = at(storage, "ask Mario")
        XCTAssertEqual(storage.attribute(.foregroundColor, at: inline, effectiveRange: nil) as? NSColor, .clear)
        XCTAssertNotEqual(storage.attribute(.foregroundColor, at: at(storage, "Then ship"), effectiveRange: nil) as? NSColor, .clear)
        let line = try? XCTUnwrap(storage.attribute(.paragraphStyle, at: at(storage, "%%a whole"), effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertLessThan(line?.maximumLineHeight ?? 99, 1, "a comment line folds away")
        styler.moveCaret(to: inline, in: storage)
        XCTAssertNotEqual(storage.attribute(.foregroundColor, at: inline, effectiveRange: nil) as? NSColor, .clear, "the caret's line shows it")
    }

    func testOnlyAClosedPairIsAComment() {
        XCTAssertTrue(NoteMarks.isCommentLine("%%hidden%%"))
        XCTAssertFalse(NoteMarks.isCommentLine("%%open"))
        XCTAssertFalse(NoteMarks.isCommentLine("%%a%% b %%c%%"), "two comments with words between are a line of text")
        XCTAssertFalse(NoteMarks.isCommentLine("100%% sure%%"))
    }

    // MARK: Footnotes

    func testAFootnoteIsARaisedNumberWithItsWordsOnHover() throws {
        let (_, storage) = styled("# F\n\nThe launch moves to Friday[^1] because pricing is open.\n\n[^1]: Decided on the call of the 18th.\n")
        let number = at(storage, "1]") // the reference's id
        let font = try XCTUnwrap(storage.attribute(.font, at: number, effectiveRange: nil) as? NSFont)
        XCTAssertLessThan(font.pointSize, MacMarkdownStyler.bodySize)
        XCTAssertGreaterThan(storage.attribute(.baselineOffset, at: number, effectiveRange: nil) as? CGFloat ?? 0, 0)
        XCTAssertEqual(storage.attribute(.toolTip, at: number, effectiveRange: nil) as? String, "Decided on the call of the 18th.")
        XCTAssertEqual(storage.attribute(.foregroundColor, at: at(storage, "[^1] because") , effectiveRange: nil) as? NSColor, .clear, "the brackets hide")
        // The definition stays readable at the foot, a size down.
        let words = try XCTUnwrap(storage.attribute(.font, at: at(storage, "Decided"), effectiveRange: nil) as? NSFont)
        XCTAssertEqual(words.pointSize, MacAppearance.noteFont(MacTokens.textSm).pointSize)
    }

    func testDefinitionsAreReadByIdFirstOneWins() {
        let text = "a[^n]\n\n[^n]: first\n[^n]: second\n  [^2]: two\n"
        XCTAssertEqual(NoteMarks.definitions(in: text), ["n": "first", "2": "two"])
        XCTAssertNil(NoteMarks.definition("a [^1]: not at the start"))
        XCTAssertEqual(NoteMarks.definition("[^1]: words")?.id, "1")
    }
}
