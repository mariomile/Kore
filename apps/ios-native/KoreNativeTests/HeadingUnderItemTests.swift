import UIKit
import XCTest
@testable import Kore_Native

/// A title under a list item, or an item's own words, looks like one at the
/// margin, set in with the item.
@MainActor
final class HeadingUnderItemTests: XCTestCase {
    /// `text` as the page draws it, the caret on its first line.
    private func drawn(_ text: String) -> NSTextStorage {
        let styler = MarkdownStyler()
        let storage = NSTextStorage(string: text)
        storage.delegate = styler
        styler.restyleAll(storage)
        return storage
    }

    private func at(_ words: String, _ storage: NSTextStorage) -> (font: UIFont, style: NSParagraphStyle, marker: ListMarker?)? {
        let text = storage.string as NSString, place = text.range(of: words).location
        guard place != NSNotFound, let font = storage.attribute(.font, at: place, effectiveRange: nil) as? UIFont,
              let style = storage.attribute(.paragraphStyle, at: place, effectiveRange: nil) as? NSParagraphStyle else { return nil }
        return (font, style, storage.attribute(.koreMarker, at: text.lineRange(for: NSRange(location: place, length: 0)).location, effectiveRange: nil) as? ListMarker)
    }

    private func isHidden(_ mark: String, before words: String, _ storage: NSTextStorage) -> Bool {
        let place = (storage.string as NSString).range(of: mark + words).location
        return (storage.attribute(.foregroundColor, at: place, effectiveRange: nil) as? UIColor) == .clear
    }

    func testATitleSetInUnderAnItemLooksLikeOneAtTheMargin() throws {
        let storage = drawn("# T\n\nwords\n\n## margin\n\n- item\n  ## inside\n  text\n\n  ## second")
        let margin = try XCTUnwrap(at("margin", storage)), inside = try XCTUnwrap(at("inside", storage)), text = try XCTUnwrap(at("text", storage))
        let second = try XCTUnwrap(at("second", storage))
        XCTAssertEqual(inside.font, margin.font)
        XCTAssertGreaterThan(inside.style.headIndent, 0)
        XCTAssertEqual(inside.style.headIndent, text.style.headIndent)
        XCTAssertEqual(inside.style.firstLineHeadIndent, inside.style.headIndent)
        XCTAssertEqual(inside.style.lineHeightMultiple, margin.style.lineHeightMultiple)
        // The first thing in its item sits nearer to it.
        XCTAssertLessThan(inside.style.paragraphSpacingBefore, margin.style.paragraphSpacingBefore)
        XCTAssertEqual(second.style.paragraphSpacingBefore, margin.style.paragraphSpacingBefore)
        XCTAssertTrue(isHidden("## ", before: "inside", storage))
    }

    func testAnItemsOwnTitleKeepsItsMarkAndItsColumn() throws {
        for mark in ["- ", "- [ ] ", "1. "] {
            let storage = drawn("# T\n\n## margin\n\n\(mark)plain\n\(mark)## title")
            let margin = try XCTUnwrap(at("margin", storage)), title = try XCTUnwrap(at("title", storage)), plain = try XCTUnwrap(at("plain", storage))
            XCTAssertEqual(title.font, margin.font, mark)
            XCTAssertEqual(title.style.headIndent, plain.style.headIndent, mark)
            XCTAssertEqual(title.marker?.kind, plain.marker?.kind, mark)
            XCTAssertTrue(isHidden("## ", before: "title", storage), mark)
        }
    }

    /// Words right under an item are more of it; right under a title, a paragraph.
    func testWordsRightUnderAnItemsTitleAreAParagraphOfTheirOwn() throws {
        let storage = drawn("# T\n\n- item\nmore\n\n- ## title\nwords")
        XCTAssertGreaterThan(try XCTUnwrap(at("more", storage)).style.headIndent, 0)
        let words = (storage.string as NSString).range(of: "words").location
        XCTAssertEqual((storage.attribute(.paragraphStyle, at: words, effectiveRange: nil) as? NSParagraphStyle)?.headIndent ?? 0, 0)
    }

    /// Hashes set in under nothing are words, as before.
    func testHashesUnderNoItemAreWords() throws {
        let storage = drawn("# T\n\nplain\n\n  ## words")
        let place = (storage.string as NSString).range(of: "## words").location
        XCTAssertEqual((storage.attribute(.font, at: place, effectiveRange: nil) as? UIFont)?.pointSize, Tokens.bodySize)
    }

    /// Typed and taken back, the page is the one a note opened so has.
    func testTheMarksComeAndGoAsTyped() {
        let styler = MarkdownStyler()
        let storage = NSTextStorage(string: "# T\n\n- item\nwords\n")
        storage.delegate = styler
        styler.restyleAll(storage)
        let place = (storage.string as NSString).range(of: "item").location
        for (range, text) in [(NSRange(location: place, length: 0), "#"), (NSRange(location: place + 1, length: 0), " "),
                              (NSRange(location: place + 1, length: 1), "")] {
            storage.replaceCharacters(in: range, with: text)
            let fresh = drawn(storage.string), words = (storage.string as NSString).range(of: "words").location
            for offset in [place + 2, words] {
                XCTAssertEqual(storage.attribute(.font, at: offset, effectiveRange: nil) as? UIFont, fresh.attribute(.font, at: offset, effectiveRange: nil) as? UIFont, storage.string)
                XCTAssertEqual((storage.attribute(.paragraphStyle, at: offset, effectiveRange: nil) as? NSParagraphStyle)?.headIndent ?? 0,
                               (fresh.attribute(.paragraphStyle, at: offset, effectiveRange: nil) as? NSParagraphStyle)?.headIndent ?? 0, storage.string)
            }
        }
    }
}
