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
        let cases: [(String, NoteMarks.TaskState)] = [("- [ ] a", .todo), ("- [x] a", .done), ("- [X] a", .done), ("- [/] a", .progress), ("- [-] a", .cancelled), ("- [>] a", .deferred), ("- [?] a", .waiting)]
        for (raw, state) in cases {
            XCTAssertEqual(NoteLine.onPage(raw).item?.mark, .task(state), raw)
            XCTAssertEqual(NoteLine.onPage(raw).item?.marker.length, 6, raw)
        }
        XCTAssertEqual(NoteLine.onPage("- [!] a").item?.mark, .bullet, "an unknown mark is a bullet's words")
    }

    func testAClickOnABoxClosesAnOpenTaskAndOpensAClosedOne() {
        XCTAssertEqual(NoteMarks.TaskState.todo.toggled, .done)
        XCTAssertEqual(NoteMarks.TaskState.progress.toggled, .done)
        XCTAssertEqual(NoteMarks.TaskState.deferred.toggled, .done)
        XCTAssertEqual(NoteMarks.TaskState.done.toggled, .todo)
        XCTAssertEqual(NoteMarks.TaskState.cancelled.toggled, .todo)
    }

    func testACancelledTaskIsStruckAndMutedAndADeferredOneIsNot() {
        let (_, storage) = styled("# T\n\n- [-] Launch on Product Hunt\n- [>] Video demo\n\nEnd.\n")
        XCTAssertNotNil(storage.attribute(.strikethroughStyle, at: at(storage, "Launch"), effectiveRange: nil))
        XCTAssertNil(storage.attribute(.strikethroughStyle, at: at(storage, "Video"), effectiveRange: nil))
        let marker = storage.attribute(.macMarker, at: at(storage, "- [>]"), effectiveRange: nil) as? MacListMarker
        XCTAssertEqual(marker?.kind, .task(.deferred))
        XCTAssertNotNil(storage.attribute(.macTask, at: at(storage, "- [>]"), effectiveRange: nil), "the deferred box takes a click")
    }

    // MARK: Emphasis

    /// A mark inside an address is one of its letters, whatever else the line holds.
    func testAnAddressBesideCodeKeepsItsUnderscores() {
        let (_, storage) = styled("# A\n\nRun `x` from https://example.com/_docs_/a and **stop**.\n\nEnd.\n")
        for mark in ["_docs", "_/a"] {
            XCTAssertNotEqual(storage.attribute(.foregroundColor, at: at(storage, mark), effectiveRange: nil) as? NSColor, .clear, mark)
        }
        XCTAssertEqual(storage.attribute(.foregroundColor, at: at(storage, "**stop"), effectiveRange: nil) as? NSColor, .clear)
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

    func testAPairOfPercentsInCodeIsCode() {
        let (_, storage) = styled("# C\n\nWrite `%%` then %%secret%% and go.\n\nEnd.\n")
        XCTAssertEqual(storage.attribute(.foregroundColor, at: at(storage, "secret"), effectiveRange: nil) as? NSColor, .clear)
        XCTAssertNotEqual(storage.attribute(.foregroundColor, at: at(storage, "then"), effectiveRange: nil) as? NSColor, .clear)
    }

    // MARK: Marks inside marks

    func testBoldAroundACommentAFootnoteOrALinkIsStillBold() throws {
        for (inside, hidden) in [("%%later%%", "later"), ("[^1]", "[^1]"), ("[[Ada]]", "[[Ada"), ("%%a**b%%", "a**b")] {
            let (_, storage) = styled("# B\n\nSo **ships \(inside) today** ok.\n\nEnd.\n")
            let words = try XCTUnwrap(storage.attribute(.font, at: at(storage, "today"), effectiveRange: nil) as? NSFont)
            XCTAssertEqual(words, MacAppearance.noteFont(MacMarkdownStyler.bodySize, .semibold), inside)
            XCTAssertEqual(storage.attribute(.foregroundColor, at: at(storage, "**ships"), effectiveRange: nil) as? NSColor, .clear, "the marks hide: \(inside)")
            XCTAssertEqual(storage.attribute(.foregroundColor, at: at(storage, hidden), effectiveRange: nil) as? NSColor, .clear, "what hid stays hidden: \(inside)")
        }
    }

    func testBoldInsideItalicAndItalicInsideBold() {
        let (_, storage) = styled("# B\n\n*\"one **two** three\"* and **four *five* six** and ***seven*** _nine *ten*_ **_eight *nought*_**\n\nSee https://example.com/_my_dir_/x now\n\nEnd.\n")
        let text = storage.string as NSString
        for index in 0..<text.length where text.character(at: index) == 42 {
            XCTAssertEqual(storage.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor, .clear, "the star at \(index) hides")
        }
        let size = MacMarkdownStyler.bodySize
        let faces: [(words: [String], font: NSFont)] = [
            (["one", "three", "nine", "ten"], MacAppearance.noteItalic(size)),
            (["four", "six"], MacAppearance.noteFont(size, .semibold)),
            (["two", "five", "seven", "eight", "nought"], MacAppearance.noteItalic(size, heavy: true)),
        ]
        let names = faces.map(\.font.fontName)
        XCTAssertEqual(Set(names).count, 3, "bold italic has a face of its own: \(names)")
        for (words, font) in faces {
            for word in words { XCTAssertEqual(storage.attribute(.font, at: at(storage, word), effectiveRange: nil) as? NSFont, font, word) }
        }
        XCTAssertNotEqual(storage.attribute(.foregroundColor, at: at(storage, "_my_dir_"), effectiveRange: nil) as? NSColor, .clear, "an address keeps its underscores")
        XCTAssertNil(NoteLine.onPage("* * *").item, "a divider is no list item")
    }

    func testCodeInsideAStrikeKeepsItsFace() throws {
        let (_, storage) = styled("# S\n\nSo ~~drop `flag` now~~ ok.\n\nEnd.\n")
        XCTAssertNotNil(storage.attribute(.strikethroughStyle, at: at(storage, "now"), effectiveRange: nil))
        XCTAssertNotNil(storage.attribute(.strikethroughStyle, at: at(storage, "flag"), effectiveRange: nil))
        XCTAssertEqual(storage.attribute(.font, at: at(storage, "flag"), effectiveRange: nil) as? NSFont, MacTokens.mono(MacMarkdownStyler.bodySize * 0.875))
    }

    func testBoldAroundCodeHoldingItsOwnMarkIsBold() {
        let (_, storage) = styled("# B\n\nSo **use `2**3` here** ok.\n\nEnd.\n")
        XCTAssertEqual(storage.attribute(.font, at: at(storage, "here"), effectiveRange: nil) as? NSFont, MacAppearance.noteFont(MacMarkdownStyler.bodySize, .semibold))
        XCTAssertNotEqual(storage.attribute(.foregroundColor, at: at(storage, "**3"), effectiveRange: nil) as? NSColor, .clear, "the code keeps its stars")
    }

    // MARK: Read-only places

    func testAReadNoteHasNoCommentsAndRaisedFootnotes() {
        XCTAssertEqual(NoteMarks.reading("Go[^1] %%x%%now `[^2]`\n%%gone%%\n```\n%%kept%%\n```\n[^1]: Words\nsee[^note]"),
                       "Go¹ now `[^2]`\n```\n%%kept%%\n```\n¹ Words\nsee(note)")
        XCTAssertEqual(LinkPeek.opening("# T\n- [/] Draft %%soon%%\n- [>] Later[^1]\n"), "Draft\nLater¹")
        XCTAssertEqual(NotePreview.readable("- [-] Dropped\n* [X] Done\n+ plain", title: "T"), ["• Dropped", "• Done", "• plain"])
    }

    func testAPreviewKeepsCodeAndDropsTheCommentAfterIt() {
        XCTAssertEqual(NotePreview.previewBody("Write `%%` then %%secret%%go.\nNext", title: "T"), "Write `%%` then go.\nNext")
        let long = (1...80).map { $0 == 70 ? "The ridge route" : "Line \($0)" }
        XCTAssertEqual(NotePreview.previewBody(long.joined(separator: "\n"), title: "T", words: ["ridge"]).components(separatedBy: "\n").prefix(5),
                       ["…", "", "Line 68", "Line 69", "The ridge route"], "a word far down is in sight")
    }

    func testEveryTaskStateHasItsSignInACard() {
        let signs = MacMarkdownText.blocks("- [ ] a\n- [/] b\n* [X] c\n+ [>] d\n- [-] e\n+ f").map { block -> String in
            if case .bullet(let words, _, let sign) = block { sign + words } else { "?" }
        }
        XCTAssertEqual(signs, ["○a", "◐b", "✓c", "→d", "✕e", "•f"])
    }

    // MARK: Footnotes

    func testAFootnoteIsARaisedNumberWithItsWordsOnHover() throws {
        let (_, storage) = styled("# F\n\nThe launch moves to Friday[^1] because pricing is open.\n\n[^1]: Decided on the call of the 18th.\n")
        let number = at(storage, "1]") // the reference's id
        let font = try XCTUnwrap(storage.attribute(.font, at: number, effectiveRange: nil) as? NSFont)
        XCTAssertLessThan(font.pointSize, MacMarkdownStyler.bodySize)
        XCTAssertGreaterThan(storage.attribute(.baselineOffset, at: number, effectiveRange: nil) as? CGFloat ?? 0, 0)
        XCTAssertEqual(storage.attribute(.macFootnote, at: number, effectiveRange: nil) as? String, "1", "the pointer on it finds its words")
        XCTAssertEqual(storage.attribute(.foregroundColor, at: at(storage, "[^1] because") , effectiveRange: nil) as? NSColor, .clear, "the brackets hide")
        // The definition stays readable at the foot, a size down.
        let words = try XCTUnwrap(storage.attribute(.font, at: at(storage, "Decided"), effectiveRange: nil) as? NSFont)
        XCTAssertEqual(words.pointSize, MacMarkdownStyler.smallSize)
    }

    func testDefinitionsAreReadByIdFirstOneWins() {
        let text = "a[^n]\n\n[^n]: first\n[^n]: second\n  [^2]: two\n"
        XCTAssertEqual(NoteMarks.definitions(in: text), ["n": "first", "2": "two"])
        XCTAssertNil(NoteMarks.definition("a [^1]: not at the start"))
        XCTAssertEqual(NoteMarks.definition("[^1]: words")?.id, "1")
    }
}
