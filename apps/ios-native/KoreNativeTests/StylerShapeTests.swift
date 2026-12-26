import UIKit
import XCTest
@testable import Kore_Native

/// Typing in a line's words moves the styler's read of the note (its
/// marked lines, sections, bullets and folds) instead of reading it again.
/// After every key it must match what a fresh read of the same text finds.
@MainActor
final class StylerShapeTests: XCTestCase {
    private let note = """
    # Title

    Intro words here

    ## One
    plain line
    - a
      - b
      plain under b
    + folded
      - child
    - c

    > [!note]- Tip
    > inside

    ## Two
    last words
    """

    private func fresh(_ string: String) -> [HeadingFolds.Section] {
        let styler = MarkdownStyler()
        let storage = NSTextStorage(string: string)
        storage.delegate = styler
        styler.restyleAll(storage)
        return styler.sections(storage.string as NSString)
    }

    /// Deleting over a tag-only line leaves none of its old range behind.
    func testDeletingOverATagLineIsSafe() {
        let text = "# T\n#voice\n\nbody words here\n\n#idea"
        for gone in [NSRange(location: 2, length: 16), NSRange(location: 0, length: (text as NSString).length), NSRange(location: 6, length: 3), NSRange(location: 20, length: 14)] {
            let styler = MarkdownStyler()
            styler.hidesTagMembership = true
            let storage = NSTextStorage(string: text)
            storage.delegate = styler
            styler.restyleAll(storage)
            storage.replaceCharacters(in: gone, with: "")
            storage.replaceCharacters(in: NSRange(location: min(gone.location, storage.length), length: 0), with: "x")
            XCTAssertEqual(storage.length, (text as NSString).length - gone.length + 1)
        }
    }

    func testTypingMovesTheShapeAsAFreshReadFindsIt() {
        let styler = MarkdownStyler()
        let storage = NSTextStorage(string: note)
        storage.delegate = styler
        styler.restyleAll(storage)
        _ = styler.sections(storage.string as NSString)
        // Runs of keys on one line (the cached path), then a jump elsewhere.
        for run in 0..<60 {
            var at = (run * 7919) % (storage.length + 1)
            for key in 0..<6 {
                if key == 4, at > 0 {
                    storage.replaceCharacters(in: NSRange(location: at - 1, length: 1), with: "")
                    at -= 1
                } else {
                    let typed = run % 9 == 0 && key == 2 ? "\n" : ["x", " ", "#", "-", "y"][(run + key) % 5]
                    storage.replaceCharacters(in: NSRange(location: at, length: 0), with: typed)
                    at += (typed as NSString).length
                }
                XCTAssertEqual(styler.sections(storage.string as NSString), fresh(storage.string), "run \(run) key \(key): \(storage.string.debugDescription)")
            }
        }
    }

    /// TextKit reports a key typed with the typing attributes as an edit of
    /// its whole paragraph: the shape still moves, and still as a fresh read finds it.
    func testAParagraphWideEditStillMovesTheShape() {
        let styler = MarkdownStyler()
        let storage = NSTextStorage(string: note)
        storage.delegate = styler
        styler.restyleAll(storage)
        _ = styler.sections(storage.string as NSString)
        var moved = 0
        MarkdownStyler.probe = { name, _ in if name == "reshape.plain" { moved += 1 } }
        defer { MarkdownStyler.probe = nil }
        for run in 0..<40 {
            var at = (run * 7919) % (storage.length + 1)
            for key in 0..<5 {
                let typed = run % 7 == 0 && key == 3 ? "\n" : ["x", " ", "y"][(run + key) % 3]
                storage.beginEditing()
                storage.replaceCharacters(in: NSRange(location: at, length: 0), with: typed)
                let text = storage.string as NSString
                storage.edited(.editedAttributes, range: text.paragraphRange(for: NSRange(location: at, length: 0)), changeInLength: 0)
                storage.endEditing()
                at += (typed as NSString).length
                XCTAssertEqual(styler.sections(storage.string as NSString), fresh(storage.string), "run \(run) key \(key): \(storage.string.debugDescription)")
            }
        }
        XCTAssertGreaterThan(moved, 40, "keys in plain lines move the shape")
    }

    /// Such an edit leaves the caret on its own line: put at the edit's end,
    /// it stood on the next line and opened that one's syntax on every key.
    func testAParagraphWideEditKeepsTheCaretOnItsLine() {
        let styler = MarkdownStyler()
        let storage = NSTextStorage(string: "Some **words** here\nNext **line**")
        storage.delegate = styler
        styler.caret = 4
        styler.restyleAll(storage)
        storage.beginEditing()
        storage.replaceCharacters(in: NSRange(location: 4, length: 0), with: "x")
        storage.edited(.editedAttributes, range: (storage.string as NSString).paragraphRange(for: NSRange(location: 4, length: 0)), changeInLength: 0)
        storage.endEditing()
        XCTAssertEqual(styler.caret, 5)
        func size(_ words: String) -> CGFloat {
            let at = (storage.string as NSString).range(of: words).location
            return (storage.attribute(.font, at: at, effectiveRange: nil) as? UIFont)?.pointSize ?? 0
        }
        XCTAssertGreaterThan(size("**words"), 1, "the caret's line shows its syntax")
        XCTAssertLessThan(size("**line"), 1, "the next line keeps its syntax hidden")
    }

    /// A key typed in a zoomed block's first line stays inside the zoom.
    func testAParagraphWideEditAtTheZoomsStartStaysInIt() {
        let styler = MarkdownStyler()
        let storage = NSTextStorage(string: "# T\n\n- item\n  - child\nafter")
        storage.delegate = styler
        styler.restyleAll(storage)
        let zoomed = NSRange(location: 5, length: 17)
        styler.setZoom(zoomed, in: storage)
        storage.beginEditing()
        storage.replaceCharacters(in: NSRange(location: 9, length: 0), with: "x")
        storage.edited(.editedAttributes, range: (storage.string as NSString).paragraphRange(for: NSRange(location: 9, length: 0)), changeInLength: 0)
        storage.endEditing()
        XCTAssertEqual(styler.zoom, NSRange(location: 5, length: 18))
    }

    /// Words still being composed (Japanese, dictation) grow the zoom as typed ones do.
    func testWordsBeingComposedStayInTheZoom() {
        let styler = MarkdownStyler()
        let storage = NSTextStorage(string: "- item\n  - child\nafter")
        storage.delegate = styler
        styler.restyleAll(storage)
        styler.setZoom(NSRange(location: 0, length: 17), in: storage)
        styler.composing = true
        for (length, words) in [(0, "に"), (1, "にほ"), (2, "日本")] {
            storage.replaceCharacters(in: NSRange(location: 16, length: length), with: words)
        }
        styler.composing = false
        XCTAssertEqual(styler.zoom.map { (storage.string as NSString).substring(with: $0) }, "- item\n  - child日本\n")
    }

    func testTypingAboveAFoldedHeadingKeepsItsSectionFolded() {
        let styler = MarkdownStyler()
        styler.folded = ["2:One:0"]
        let storage = NSTextStorage(string: note)
        storage.delegate = styler
        styler.restyleAll(storage)
        func bodyHidden() -> Bool {
            let at = (storage.string as NSString).range(of: "plain line").location
            return ((storage.attribute(.font, at: at, effectiveRange: nil) as? UIFont)?.pointSize ?? 99) < 1
        }
        XCTAssertTrue(bodyHidden())
        var at = (storage.string as NSString).range(of: "Intro words").location + 5
        for key in ["a", "b", "c"] {
            storage.replaceCharacters(in: NSRange(location: at, length: 0), with: key)
            at += 1
            XCTAssertTrue(bodyHidden(), "after \(key)")
            XCTAssertEqual(styler.sections(storage.string as NSString), fresh(storage.string))
        }
    }

    /// A folded heading elsewhere costs a key nothing: only the lines around it are styled.
    func testTypingInAListWithAFoldedHeadingStylesOnlyItsLines() {
        let items = (0..<300).map { "- item \($0) of the list" }.joined(separator: "\n")
        let styler = MarkdownStyler()
        styler.folded = ["2:Shut:0"]
        let storage = NSTextStorage(string: "# T\n\n## Shut\naway\n\n## List\n\(items)\n\n## End\nlast")
        storage.delegate = styler
        styler.restyleAll(storage)
        var at = (storage.string as NSString).range(of: "item 150").location
        styler.caret = at
        styler.restyleLines(storage, at: [at])
        for key in ["a", "b", " ", "c", "\n", "-", " ", "d"] {
            var styled = 0
            styler.onStyled = { styled += $0.length }
            storage.replaceCharacters(in: NSRange(location: at, length: 0), with: key)
            at += 1
            XCTAssertLessThan(styled, 300, "after \(key.debugDescription)")
        }
    }

    /// The look of each line that lines far from an edit can lose or keep by
    /// mistake: put away or not, its chevron, its indent and its card.
    private func looks(_ storage: NSTextStorage) -> [String] {
        let text = storage.string as NSString
        var out: [String] = [], at = 0
        while at < text.length {
            let line = text.lineRange(for: NSRange(location: at, length: 0))
            let style = storage.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle
            let away = style.map { $0.maximumLineHeight > 0 && $0.maximumLineHeight < 1 } ?? false
            let mark = storage.attribute(.koreFold, at: at, effectiveRange: nil) as? FoldMark
            let card = storage.attribute(.koreCard, at: at, effectiveRange: nil) != nil
            out.append("\(away) \(mark.map { "\($0.key) \($0.folded)" } ?? "-") \(style?.headIndent ?? 0) \(card)")
            at = NSMaxRange(line)
        }
        return out
    }

    private func assertDrawsAsReopened(_ storage: NSTextStorage, _ styler: MarkdownStyler, _ step: String, line: UInt = #line) {
        let reopened = MarkdownStyler()
        reopened.folded = styler.folded
        reopened.caret = styler.caret
        let other = NSTextStorage(string: storage.string)
        other.delegate = reopened
        reopened.restyleAll(other)
        XCTAssertEqual(looks(storage), looks(other), "\(step): \(storage.string.debugDescription)", line: line)
    }

    /// After any edit the folds draw as after a reopen: which lines are away,
    /// and what each chevron folds, far from the edit too.
    func testFoldsDrawAsAfterAReopenWhateverIsTyped() {
        let text = "# Title\n\n## One\nfirst\n\n- a\n  - b\n  - c\n  - d\n\n+ shut\n  - e\n  - f\n  - g\n\n## Two\nwords\n\n## One\nagain\n\nmore\n\n> [!note]- Tip\n> one\n> two\n> three\n\n### Sub\nh\n\nlast"
        let typed = ["x", "\n", "", "#", " ", "## One\n", "+", "- ", "two\nlines", ""]
        for run in 0..<80 {
            let styler = MarkdownStyler()
            styler.folded = ["2:One:0", "3:Sub:0"]
            let storage = NSTextStorage(string: text)
            storage.delegate = styler
            styler.restyleAll(storage)
            var at = (run * 7919) % (storage.length + 1)
            styler.caret = at
            styler.restyleLines(storage, at: [at])
            for key in 0..<8 {
                let words = typed[(run + key * 3) % typed.count]
                let gone = words.isEmpty ? min(at, 1 + run % 9) : 0
                storage.replaceCharacters(in: NSRange(location: at - gone, length: gone), with: words)
                at += (words as NSString).length - gone
                // Then the page hears where the caret went (`moveCaret`).
                let text = storage.string as NSString
                let old = styler.caret ?? at
                styler.caret = at
                if BlockModel.line(at: old, in: text) != BlockModel.line(at: at, in: text) { styler.restyleLines(storage, at: [old, at], apart: true) }
                assertDrawsAsReopened(storage, styler, "run \(run) key \(key)")
            }
        }
    }

    /// An edit that ends or begins a callout or a list item restyles all of
    /// its lines, a new line shows the empty line it pushed down, and an edit
    /// that takes a code block away leaves no code behind.
    func testLinesThatHungOnTheEditedOneFollowIt() {
        for (text, gone, typed) in [
            ("> [!tip] T\n> a\n> b\n> c\n\nend", "]", ""),
            ("> [!tip] T\n> a\n> b\n> c\n> d\n\nend", "> a", "a"),
            ("- a\none\ntwo\nthree\n\nend", "- ", ""),
            ("a\none\ntwo\nthree\n\nend", "a\none", "- a\none"),
            ("- p\n- a\none\ntwo\nthree\n\nend", "- a", "  - a"),
            ("one\n\n- a\n\nend", "one", "one\n"),
        ] {
            // The first key in the line, then one after others there.
            for keys in [0, 2] {
                let styler = MarkdownStyler()
                let storage = NSTextStorage(string: text)
                storage.delegate = styler
                styler.restyleAll(storage)
                let end = (text as NSString).range(of: gone).location + (gone as NSString).length
                let words = NSMaxRange((text as NSString).lineRange(for: NSRange(location: end - 1, length: 0))) - 1
                for _ in 0..<keys { storage.replaceCharacters(in: NSRange(location: words, length: 0), with: "x") }
                storage.replaceCharacters(in: (storage.string as NSString).range(of: gone), with: typed)
                assertDrawsAsReopened(storage, styler, "\(keys) keys, \(text.debugDescription)")
            }
        }
        let styler = MarkdownStyler()
        let storage = NSTextStorage(string: "one\ntwo\n```\ncode\n```\nend")
        storage.delegate = styler
        styler.restyleAll(storage)
        storage.replaceCharacters(in: (storage.string as NSString).range(of: "```\ncode\n```\n"), with: "")
        XCTAssertEqual(styler.fences(in: storage.string as NSString), [])
        assertDrawsAsReopened(storage, styler, "a fence cut away")
    }

    /// A callout's head typed key by key, and a quote turned into a heading,
    /// are lines the note's scan gains.
    func testMarksTypedOnAMarkedLineReachTheShape() {
        for (before, keys, gone) in [("> ", ["[", "!", "n", "o", "t", "e", "]", "-", " ", "T"], 0), ("> Foo", ["x"], 0), ("> Foo", ["#"], 1)] {
            let text = "# T\n\n\(before)\n> body\n\nend"
            let styler = MarkdownStyler()
            let storage = NSTextStorage(string: text)
            storage.delegate = styler
            styler.restyleAll(storage)
            _ = styler.sections(storage.string as NSString)
            let start = 5
            var at = start + (before as NSString).length
            storage.replaceCharacters(in: NSRange(location: at, length: 0), with: " ")
            at = gone > 0 ? start : at + 1
            for (n, key) in keys.enumerated() {
                storage.replaceCharacters(in: NSRange(location: at, length: n == 0 ? gone : 0), with: key)
                at += 1
                XCTAssertEqual(styler.sections(storage.string as NSString), fresh(storage.string), storage.string.debugDescription)
            }
        }
    }

    /// The gap over a block typed under blank lines draws as after a reopen,
    /// and so do the blank lines its removal leaves.
    func testABlockUnderBlankLinesRestylesTheirBreak() {
        func heights(_ s: NSTextStorage) -> [CGFloat] {
            (0..<s.length).map { (s.attribute(.paragraphStyle, at: $0, effectiveRange: nil) as? NSParagraphStyle)?.maximumLineHeight ?? -1 }
        }
        let styler = MarkdownStyler()
        let storage = NSTextStorage(string: "para")
        storage.delegate = styler
        styler.restyleAll(storage)
        func check(_ step: String) {
            let reopened = NSTextStorage(string: storage.string)
            let other = MarkdownStyler()
            reopened.delegate = other
            other.restyleAll(reopened)
            XCTAssertEqual(heights(storage), heights(reopened), step)
        }
        for key in ["\n", "\n", "\n", "b"] {
            storage.replaceCharacters(in: NSRange(location: storage.length, length: 0), with: key)
            check("typed \(key.debugDescription)")
        }
        storage.replaceCharacters(in: NSRange(location: storage.length - 1, length: 1), with: "")
        check("deleted")
    }

    func testTypingAtTheNoteEndGrowsTheLastSection() {
        let styler = MarkdownStyler()
        let storage = NSTextStorage(string: note)
        storage.delegate = styler
        styler.restyleAll(storage)
        _ = styler.sections(storage.string as NSString)
        for _ in 0..<5 {
            storage.replaceCharacters(in: NSRange(location: storage.length, length: 0), with: "z")
            XCTAssertEqual(styler.sections(storage.string as NSString), fresh(storage.string))
        }
    }
}
