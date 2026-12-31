import AppKit
import XCTest
@testable import Kore_Native

/// The editor's speed work (PR 1033's Mac half): a table measured once per
/// styling pass, a long note's first load styled head first, and the rest
/// held while its page is out of sight.
@MainActor final class EditorWorkTests: XCTestCase {
    private let table = "| Name | Notes |\n| --- | --- |\n| A | short |\n| Longer name | x |\n"

    private func advanceAll(_ text: NSString, width: CGFloat) -> (layout: EditorSyntax.TableLayout, measured: Int)? {
        var layout = EditorSyntax.TableLayout(), measured = 0
        var i = 0
        while i < text.length {
            let line = text.paragraphRange(for: NSRange(location: i, length: 0))
            guard layout.advance(text, line, active: false, on: EditorSyntax.TablePage(width: width, pad: 12, margin: 8) { cell, _ in
                measured += 1
                return CGFloat(cell.count * 7)
            }) else { return nil }
            i = NSMaxRange(line)
        }
        return (layout, measured)
    }

    func testATableIsMeasuredOncePerPass() throws {
        let (layout, measured) = try XCTUnwrap(advanceAll(table as NSString, width: 600))
        // Three rows with two cells each; the separator row is never measured.
        XCTAssertEqual(measured, 6)
        XCTAssertTrue(layout.last)
        XCTAssertEqual(layout.edges.count, 3)
        // The grid spans the column, as Tauri's does.
        XCTAssertEqual(try XCTUnwrap(layout.edges.last), 600, accuracy: 0.5)
    }

    /// Every selected block gets its card, the blank lines between them too
    /// (they once ended the walk, and only the first paragraph was shown).
    func testSelectedBlocksStepOverBlankLines() {
        let styler = MacMarkdownStyler()
        styler.titleFromFirstHeading = false
        let text = "One.\n\nTwo.\n\n- a\n\t- b\n\nThree.\n" as NSString
        let blocks = BlockModel.blocks(in: NSRange(location: 0, length: text.length), of: text) { styler.gripBlock(at: $0, in: text) }
        XCTAssertEqual(blocks.map { text.substring(with: $0) }, ["One.\n", "Two.\n", "- a\n\t- b\n", "Three.\n"])
    }

    /// A selected block's card sits on its letters, not on the room TextKit
    /// leaves between lines (the text once hung 7 points low in it).
    func testASelectedBlocksCardIsCentredOnItsLetters() throws {
        let styler = MacMarkdownStyler()
        styler.titleFromFirstHeading = false
        let view = MacNoteTextView(usingTextLayoutManager: true)
        view.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        view.textStorage?.delegate = styler
        view.string = "Intro.\n\n- one\n- two\n\nLast words.\n"
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let layout = try XCTUnwrap(view.textLayoutManager), content = try XCTUnwrap(layout.textContentManager)
        layout.ensureLayout(for: layout.documentRange)
        let text = view.string as NSString
        let cap = MacAppearance.noteFont(MacMarkdownStyler.bodySize).capHeight
        for words in ["Intro.", "two", "Last words."] {
            let block = text.lineRange(for: text.range(of: words))
            let start = try XCTUnwrap(content.location(content.documentRange.location, offsetBy: block.location))
            let fragment = try XCTUnwrap(layout.textLayoutFragment(for: start)), row = try XCTUnwrap(fragment.textLineFragments.first)
            let letters = fragment.layoutFragmentFrame.minY + view.textContainerOrigin.y + row.typographicBounds.minY + row.glyphOrigin.y - cap / 2
            let card = try XCTUnwrap(view.blockWashFrame(block))
            XCTAssertEqual(card.midY, letters, accuracy: 1, words)
        }
    }

    /// The lines restyled as the caret leaves them count in the cards' place:
    /// the first card once sat one line too high after ⇧↑ and ⇧↓.
    func testBlockCardsFollowLinesRestyledAboveThem() throws {
        let styler = MacMarkdownStyler()
        styler.titleFromFirstHeading = false
        let view = MacNoteTextView(usingTextLayoutManager: true)
        view.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        view.textStorage?.delegate = styler
        view.string = "Keep.\n\nOne.\n\nTwo."
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let storage = try XCTUnwrap(view.textStorage), layout = try XCTUnwrap(view.textLayoutManager)
        let text = view.string as NSString
        let blocks = ["One.", "Two."].map { text.lineRange(for: text.range(of: $0)) }
        styler.moveCaret(to: 0, in: storage)
        layout.ensureLayout(for: layout.documentRange)
        styler.moveCaret(to: blocks[0].location, in: storage)
        view.showBlockSelection(blocks)
        let shown = view.blockWashes
        layout.ensureLayout(for: layout.documentRange)
        view.placeBlockCards()
        XCTAssertEqual(shown.count, 2)
        for (early, settled) in zip(shown, view.blockWashes) { XCTAssertEqual(early.minY, settled.minY, accuracy: 0.5) }
    }

    /// It keeps its columns and slides under the page's edge.
    func testATableWithNoRoomForItsColumnsScrolls() throws {
        let layout = try XCTUnwrap(advanceAll(table as NSString, width: 60)).layout
        XCTAssertNotNil(layout.scroll)
        XCTAssertEqual(layout.edges.count, 3)
        XCTAssertGreaterThan(try XCTUnwrap(layout.edges.last), 60)
    }

    /// A7: no grid lines. Only the header row is marked for its surface
    /// band; body rows are told apart by space alone.
    func testOnlyATablesHeaderRowIsDrawn() {
        let styler = MacMarkdownStyler()
        let storage = NSTextStorage()
        storage.delegate = styler
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "# T\n\n" + table + "\nEnd.\n")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let text = storage.string as NSString
        let head = storage.attribute(.macTable, at: text.range(of: "| Name").location, effectiveRange: nil) as? MacTableRow
        let body = storage.attribute(.macTable, at: text.range(of: "| A |").location, effectiveRange: nil) as? MacTableRow
        let end = storage.attribute(.macTable, at: text.range(of: "| Longer").location, effectiveRange: nil) as? MacTableRow
        XCTAssertEqual(head?.first, true)
        XCTAssertEqual(body?.first, false)
        XCTAssertEqual(end?.last, true)
    }

    func testPlainTextIsNoTable() {
        var layout = EditorSyntax.TableLayout()
        let text = "just a line\n" as NSString
        XCTAssertFalse(layout.advance(text, NSRange(location: 0, length: text.length), active: false, on: EditorSyntax.TablePage(width: 600, pad: 12, margin: 8) { _, _ in 1 }))
    }

    func testNoFenceMeansNoFenceScan() {
        XCTAssertTrue(BlockModel.fences(in: String(repeating: "plain words\n", count: 200) as NSString, after: nil).isEmpty)
        XCTAssertEqual(BlockModel.fences(in: "```\ncode\n```\n" as NSString, after: nil).count, 1)
    }

    /// Rows look like a table while they are one, whatever the edit: every
    /// single deletion in two notes, put back after (random keys, seed 5448289).
    func testRowsAreDrawnAsATableOnlyWhileTheyAreOne() {
        func rows(_ storage: NSTextStorage) -> [String] {
            let text = storage.string as NSString
            var rows: [String] = [], at = 0
            while at < text.length {
                let line = text.lineRange(for: NSRange(location: at, length: 0))
                let row = storage.attribute(.macTable, at: line.location, effectiveRange: nil) as? MacTableRow
                rows.append(row.map { "first \($0.first) last \($0.last)" } ?? "words")
                at = NSMaxRange(line)
            }
            return rows
        }
        func styled(_ note: String) -> NSTextStorage {
            let styler = MacMarkdownStyler(), storage = NSTextStorage()
            storage.delegate = styler
            storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: note)
            // The delegate is weak, and each storage keeps its own styler.
            objc_setAssociatedObject(storage, "styler", styler, .OBJC_ASSOCIATION_RETAIN)
            return storage
        }
        for note in ["a\n\n|b|c|\n|-|-|\n|1|2|\n| | |", "|b|\n|-|\n|1|\n\nd"] {
            let length = (note as NSString).length
            // A newline pasted or put back in a row leaves two lines.
            for start in 0..<length {
                let storage = styled(note)
                storage.replaceCharacters(in: NSRange(location: start, length: 0), with: "\n")
                XCTAssertEqual(rows(storage), rows(styled(storage.string)), "\(note.debugDescription), a newline at \(start)")
            }
            for start in 0..<length {
                for end in (start + 1)...length {
                    let storage = styled(note), gone = NSRange(location: start, length: end - start), words = (note as NSString).substring(with: gone)
                    storage.replaceCharacters(in: gone, with: "")
                    XCTAssertEqual(rows(storage), rows(styled(storage.string)), "\(note.debugDescription) without \(gone)")
                    storage.replaceCharacters(in: NSRange(location: start, length: 0), with: words)
                    XCTAssertEqual(rows(storage), rows(styled(note)), "\(note.debugDescription), \(gone) put back")
                }
            }
        }
    }

    /// An edit that takes a code block's mark away leaves no code behind it,
    /// whatever lines it touched: every single deletion in a note with two
    /// blocks, and the whole note replaced.
    func testCodeEndsWithItsMarks() {
        let notes = ["a\n\n```\nx\n```\nb\n\n~~~\ny\n~~~\nc", "```\nx\n```", "a\n```\nx\n\nb"]
        for note in notes {
            let length = (note as NSString).length
            for start in 0..<length {
                for end in (start + 1)...length {
                    for typed in ["", "words\n"] {
                        let styler = MacMarkdownStyler(), storage = NSTextStorage()
                        storage.delegate = styler
                        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: note)
                        storage.replaceCharacters(in: NSRange(location: start, length: end - start), with: typed)
                        XCTAssertEqual(styler.fences, BlockModel.fences(in: storage.string as NSString, after: nil),
                                       "\(note.debugDescription), \(start)..<\(end) became \(typed.debugDescription)")
                    }
                }
            }
        }
    }

    /// A long note's last line, a heading far past the first slice.
    private func longNote() -> String {
        String(repeating: "A plain line of words to fill the note.\n", count: 600) + "# Far heading\n"
    }

    private func headingSize(_ storage: NSTextStorage) -> CGFloat {
        let at = (storage.string as NSString).range(of: "Far heading").location
        return (storage.attribute(.font, at: at, effectiveRange: nil) as? NSFont)?.pointSize ?? 0
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func testALongNoteStylesItsTailWhileShown() {
        let styler = MacMarkdownStyler()
        let storage = NSTextStorage()
        storage.delegate = styler
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: longNote())
        spin(1)
        XCTAssertGreaterThan(headingSize(storage), MacMarkdownStyler.bodySize)
    }

    func testAPausedPageHoldsItsTailAndPicksItUpWhenShown() {
        let styler = MacMarkdownStyler()
        styler.tailPaused = true
        let storage = NSTextStorage()
        storage.delegate = styler
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: longNote())
        spin(0.5)
        XCTAssertLessThanOrEqual(headingSize(storage), MacMarkdownStyler.bodySize)
        styler.tailPaused = false
        spin(1)
        XCTAssertGreaterThan(headingSize(storage), MacMarkdownStyler.bodySize)
    }

    /// A property changed leaves the note's lines as they are drawn; one that
    /// makes it private, or a properties' end that goes, reads it all again.
    func testAPropertyStylesNoLineOfTheNote() throws {
        func styled(_ text: String) -> (styler: MacMarkdownStyler, storage: NSTextStorage) {
            let styler = MacMarkdownStyler(), storage = NSTextStorage()
            storage.delegate = styler
            storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: text)
            spin(0.2)
            return (styler, storage)
        }
        func looks(_ storage: NSTextStorage) -> [[NSObject?]] {
            (0..<storage.length).map { at in
                [NSAttributedString.Key.font, .paragraphStyle].map { storage.attribute($0, at: at, effectiveRange: nil) as? NSObject }
            }
        }
        let kept = NSAttributedString.Key("test.kept")
        let note = "---\nstatus: active\ntags:\n  - tide\n---\n\n# Harbour\n\n- Pier **one**\n\t- Boat\n\n```\ncode\n```\n\nLast words.\n"
        for (old, new, isKept) in [("active", "a long time done", true), ("active", "off", true), ("  - tide\n", "  - tide\n  - sea\n", true), ("tags:\n  - tide\n", "", true),
                                   ("status: active", "private: true", false), ("tide\n---\n", "tide\n", false)] {
            let page = styled(note)
            page.storage.addAttribute(kept, value: true, range: (note as NSString).range(of: "Last"))
            page.storage.replaceCharacters(in: (note as NSString).range(of: old), with: new)
            let now = page.storage.string, fresh = styled(now)
            XCTAssertEqual(page.storage.attribute(kept, at: (now as NSString).range(of: "Last").location, effectiveRange: nil) != nil, isKept, "\(old) is \(new)")
            XCTAssertEqual(page.styler.frontmatter, fresh.styler.frontmatter, "\(old) is \(new)")
            XCTAssertEqual(page.styler.fences, fresh.styler.fences, "\(old) is \(new)")
            XCTAssertEqual(page.styler.previewsAllowed, fresh.styler.previewsAllowed, "\(old) is \(new)")
            XCTAssertTrue(looks(page.storage) == looks(fresh.storage), "\(old) is \(new): it looks as if opened that way")
        }
    }
}

/// A note written `---…---`, a blank line, `# Title` (Mario's Priorità P0):
/// its heading is still the title, as in Tauri, so the properties sit under
/// it and the title has no grip.
@MainActor final class TitleLineTests: XCTestCase {
    private let note = "---\nstatus: active\ntags:\n  - type/goal\n---\n\n# Priorità P0\n\n#type/reference\n\nSonno // Dieta\n" as NSString

    func testTheTitleIsFoundPastBlankLines() throws {
        let title = try XCTUnwrap(MacMarkdownStyler.titleLine(note))
        XCTAssertEqual(note.substring(with: title), "# Priorità P0\n")
        XCTAssertNil(MacMarkdownStyler.titleLine("---\na: 1\n---\n\nPlain first line\n# Later\n" as NSString))
        XCTAssertNotNil(MacMarkdownStyler.titleLine("# Bare title\nBody\n" as NSString))
    }

    func testTheTitleAfterABlankLineIsStyledAsTheTitleAndHasNoGrip() throws {
        let styler = MacMarkdownStyler()
        let storage = NSTextStorage()
        storage.delegate = styler
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: note as String)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let title = try XCTUnwrap(MacMarkdownStyler.titleLine(note))
        let size = (storage.attribute(.font, at: title.location + 3, effectiveRange: nil) as? NSFont)?.pointSize ?? 0
        XCTAssertGreaterThan(size, MacTokens.text2xl, "the H1 is drawn at the title's size")
        XCTAssertNil(styler.gripBlock(at: title, in: note))
    }
}

/// `---` reads as Tauri's divider: hidden dashes on a line its fragment draws.
@MainActor final class RuleLineTests: XCTestCase {
    func testADividerLineIsMarkedForTheRuleFragment() {
        let styler = MacMarkdownStyler()
        let storage = NSTextStorage()
        storage.delegate = styler
        let text = "# Title\n\nAbove\n\n---\n\nBelow\n"
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: text)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let at = (text as NSString).range(of: "---").location
        XCTAssertEqual(storage.attribute(.macRule, at: at, effectiveRange: nil) as? Bool, true)
        XCTAssertEqual(storage.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor, .clear)
    }
}

/// Mario 2026-12-18 ("il cursore sbagliato"): the I-beam showed over
/// Settings and other pieces drawn above a note, because the text view gives
/// its clip view an area-wide document cursor.
@MainActor final class PagePointerTests: XCTestCase {
    private func scroll(_ clip: NSClipView) -> NSScrollView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        scroll.contentView = clip
        let text = NSTextView(frame: scroll.bounds)
        scroll.documentView = text
        text.isSelectable = false
        text.isSelectable = true
        text.isEditable = true
        return scroll
    }

    func testAPageHasNoAreaWideTextCursor() {
        let plain = scroll(NSClipView())
        print("[kore-mac] plain clip document cursor: \(plain.contentView.documentCursor == .iBeam ? "I-beam" : String(describing: plain.contentView.documentCursor))")
        XCTAssertNil(scroll(PageClipView()).contentView.documentCursor)
        XCTAssertNil(scroll(PageClipView()).documentCursor)
        XCTAssertNil(scroll(PassthroughClipView()).contentView.documentCursor)
    }
}

/// One block rule on both apps (Mario 2026-12-19): the grip carries a
/// table or an X card whole, from any of its lines.
@MainActor final class GripAtomTests: XCTestCase {
    func testTheGripCarriesATableWhole() throws {
        let note = "# Title\n\nAbove\n\n| a | b |\n| --- | --- |\n| 1 | 2 |\n\nBelow\n" as NSString
        let styler = MacMarkdownStyler()
        let storage = NSTextStorage()
        storage.delegate = styler
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: note as String)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let row = note.lineRange(for: NSRange(location: note.range(of: "| 1 |").location, length: 0))
        let block = try XCTUnwrap(styler.gripBlock(at: row, in: note))
        XCTAssertEqual(note.substring(with: block), "| a | b |\n| --- | --- |\n| 1 | 2 |\n")
    }
}
