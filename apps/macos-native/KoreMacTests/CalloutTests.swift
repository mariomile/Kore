import AppKit
import XCTest
@testable import Kore_Native

/// Callouts as Tauri draws them (Mario 2026-12-20, "da migliorare
/// visualizzazione Callout"): a `- ` line inside one is a bullet, not a dash.
final class CalloutTests: XCTestCase {
    private static let note = "> [!summary] What's in it\n> Some words.\n>\n> - 401 means who are you\n> - 403 means not allowed\n> 1. First\n"

    /// The last line keeps the callout's inset under it (it once sat on the
    /// block's bottom edge), and no more than the title has above it.
    @MainActor func testTheLastLineKeepsItsRoom() throws {
        let styler = MacMarkdownStyler()
        styler.titleFromFirstHeading = false
        let view = MacNoteTextView(usingTextLayoutManager: true)
        view.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        view.textStorage?.delegate = styler
        view.string = "Intro.\n\n> [!note] Title\n> Last line.\n\nAfter.\n"
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let layout = try XCTUnwrap(view.textLayoutManager), content = try XCTUnwrap(layout.textContentManager)
        layout.ensureLayout(for: layout.documentRange)
        let text = view.string as NSString
        let line = text.lineRange(for: text.range(of: "Last line."))
        let start = try XCTUnwrap(content.location(content.documentRange.location, offsetBy: line.location))
        let fragment = try XCTUnwrap(layout.textLayoutFragment(for: start)), row = try XCTUnwrap(fragment.textLineFragments.last)
        let under = fragment.layoutFragmentFrame.height - MacBlock.outer - row.typographicBounds.maxY
        XCTAssertEqual(under, MacBlock.inner, accuracy: 1.5)
    }

    /// Turn into keeps a nested item's callout in its list, indented.
    func testACalloutUnderAnItemDrawsAsOne() {
        let storage = NSTextStorage(string: "- Plan\n\t> [!NOTE]\n\t> one\n\t- two\n")
        let styler = MacMarkdownStyler()
        storage.delegate = styler
        styler.restyleAll(storage)
        let text = storage.string as NSString, one = text.range(of: "\t> one")
        let title = storage.attribute(.macBlock, at: text.range(of: "\t> [!NOTE]").location, effectiveRange: nil) as? MacBlock
        XCTAssertEqual(title?.first, true, "its first line is the title, with the icon")
        let block = storage.attribute(.macBlock, at: one.location, effectiveRange: nil) as? MacBlock
        XCTAssertEqual(block?.kind, "note")
        XCTAssertEqual(block?.last, true)
    }

    /// Under the title's own ink, what its inline marks hide stays hidden.
    func testATitleHidesItsInlineMarks() {
        let styler = MacMarkdownStyler()
        let storage = NSTextStorage(string: "Intro.\n\n> [!note] Trip [[2031-03-04]] with [[Ada Moss|Ada]] and **maps**\n> Body.\n")
        storage.delegate = styler
        styler.restyleAll(storage)
        let text = storage.string as NSString
        for mark in ["[[2031", "[[Ada Moss|", "**"] {
            let range = text.range(of: mark)
            for index in [range.location, range.location + 1] {
                XCTAssertEqual(storage.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor, .clear, mark)
            }
        }
        XCTAssertNotNil(storage.attribute(.macChipLabel, at: text.range(of: "2031").location, effectiveRange: nil), "the date draws as its chip")
    }

    func testABulletInsideACalloutDrawsAsABullet() {
        let styler = MacMarkdownStyler()
        let storage = NSTextStorage(string: Self.note)
        storage.delegate = styler
        styler.restyleAll(storage)
        let text = storage.string as NSString
        let line = text.lineRange(for: text.range(of: "401"))
        let marker = storage.attribute(.macMarker, at: line.location, effectiveRange: nil) as? MacListMarker
        XCTAssertEqual(marker?.kind, .bullet, "the line draws a bullet")
        XCTAssertNotNil(storage.attribute(.macBlock, at: line.location, effectiveRange: nil), "still inside the callout's block")
        let dash = text.range(of: "- 401")
        let style = storage.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertGreaterThan(style?.headIndent ?? 0, MacBlock.padding, "the item sits in the list column")
        XCTAssertEqual(storage.attribute(.foregroundColor, at: dash.location, effectiveRange: nil) as? NSColor, NSColor.clear,
                       "the dash itself is not drawn")
        let ordered = text.lineRange(for: text.range(of: "First"))
        XCTAssertNil(storage.attribute(.macMarker, at: ordered.location, effectiveRange: nil), "a number stays as typed")
    }
}
