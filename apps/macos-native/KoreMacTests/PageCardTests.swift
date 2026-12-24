import AppKit
import XCTest
@testable import Kore_Native

/// A page inside a note as the Mac draws it (page-block-plugin): closed, one
/// card over lines that stay in the file; open, the note is that page and
/// its lines read from the margin.
@MainActor final class PageCardTests: XCTestCase {
    static let note = """
    - Trip plan ^page-tr1p01
      - Book the flights
      - Pack light
    - Sibling
    """

    private func styled(_ text: String = note) -> (MacMarkdownStyler, NSTextStorage) {
        let styler = MacMarkdownStyler()
        let storage = NSTextStorage(string: text)
        storage.delegate = styler
        styler.restyleAll(storage)
        return (styler, storage)
    }

    private func value(_ key: NSAttributedString.Key, _ storage: NSTextStorage, _ words: String) -> Any? {
        storage.attribute(key, at: (storage.string as NSString).range(of: words).location, effectiveRange: nil)
    }

    private func hidden(_ storage: NSTextStorage, _ words: String) -> Bool {
        (value(.font, storage, words) as? NSFont).map { $0.pointSize < 1 } ?? false
    }

    func testAClosedPageIsOneCard() throws {
        let (styler, storage) = styled()
        XCTAssertEqual(styler.pages.count, 1)
        let card = try XCTUnwrap(value(.macPage, storage, "- Trip plan") as? MacPageCard)
        XCTAssertEqual(card.title, "Trip plan")
        let shape = try XCTUnwrap(value(.paragraphStyle, storage, "- Trip plan") as? NSParagraphStyle)
        XCTAssertEqual(shape.minimumLineHeight, card.height, "the line is as tall as its card")
        XCTAssertTrue(hidden(storage, "Book the flights"))
        XCTAssertFalse(hidden(storage, "Sibling"))
    }

    func testAnOpenPageReadsFromTheMargin() throws {
        let (styler, storage) = styled()
        let text = storage.string as NSString
        styler.setZoom(styler.pages[0].block, in: storage)
        XCTAssertTrue(styler.pages.isEmpty, "the page being read is no card")
        XCTAssertFalse(hidden(storage, "Book the flights"))
        XCTAssertTrue(hidden(storage, "  - Book the flights"), "the whitespace that nests it is out of sight")
        XCTAssertTrue(hidden(storage, " ^page-tr1p01"))
        XCTAssertTrue(hidden(storage, "Sibling"))
        let line = text.lineRange(for: text.range(of: "Book the flights"))
        let marker = try XCTUnwrap(storage.attribute(.macMarker, at: line.location, effectiveRange: nil) as? MacListMarker)
        let (_, plain) = styled("- Book the flights\n")
        let margin = try XCTUnwrap(plain.attribute(.macMarker, at: 0, effectiveRange: nil) as? MacListMarker)
        XCTAssertEqual(marker.center, margin.center, "its bullet stands where a top bullet does")
        styler.setZoom(nil, in: storage)
        XCTAssertTrue(hidden(storage, "Book the flights"), "closed again")
    }

    func testTheIdMakesAndUnmakesTheCard() {
        let (styler, storage) = styled(Self.note.replacingOccurrences(of: " ^page-tr1p01", with: ""))
        XCTAssertFalse(hidden(storage, "Book the flights"))
        storage.replaceCharacters(in: NSRange(location: ("- Trip plan" as NSString).length, length: 0), with: " ^page-tr1p01")
        styler.settlePages(in: storage)
        XCTAssertEqual(styler.pages.count, 1)
        XCTAssertTrue(hidden(storage, "Pack light"))
        storage.replaceCharacters(in: (storage.string as NSString).range(of: " ^page-tr1p01"), with: "")
        styler.settlePages(in: storage)
        XCTAssertTrue(styler.pages.isEmpty)
        XCTAssertFalse(hidden(storage, "Pack light"))
    }
}
