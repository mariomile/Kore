import AppKit
import XCTest
@testable import Kore_Native

/// An X post saved as Markdown (the share sheet's and placed-capture.ts's
/// byline plus quote) reads as Tauri's card, not as raw Markdown.
@MainActor final class XPostCardTests: XCTestCase {
    static let note = """
    # Links

    - ![|40](assets/x-avatar-austin_rief.jpg) **Austin Rief** [@austin_rief](https://x.com/austin_rief) [17 Dec 2026](https://x.com/austin_rief/status/2001234567890123456) [[X posts]]
      > We are in the hottest B2B ad sales market I've ever seen.
      >
      > If you're a B2B creator, now is the time to get rich.
    - After the post
    """ as NSString

    private func styled() -> NSTextStorage {
        let styler = MacMarkdownStyler()
        let storage = NSTextStorage()
        storage.delegate = styler
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: Self.note as String)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        return storage
    }

    private func line(_ prefix: String) -> NSRange {
        let at = Self.note.range(of: prefix)
        return Self.note.lineRange(for: NSRange(location: at.location, length: 0))
    }

    func testTheBylineIsDrawnAndTheQuoteSitsInOneCard() throws {
        let storage = styled()
        let byline = try XCTUnwrap(storage.attribute(.macBlock, at: line("- ![").location, effectiveRange: nil) as? MacBlock)
        XCTAssertEqual(byline.kind, MacBlock.post)
        XCTAssertTrue(byline.first)
        XCTAssertEqual(byline.byline?.name, "Austin Rief")
        XCTAssertEqual(byline.byline?.handle, "@austin_rief")
        XCTAssertEqual(byline.byline?.pill, "X posts")
        XCTAssertEqual(byline.byline?.post?.absoluteString, "https://x.com/austin_rief/status/2001234567890123456", "the byline opens the post")
        // The quote's words are plain text in the card, its `>` out of sight.
        let words = line("  > We are")
        let quote = try XCTUnwrap(storage.attribute(.macBlock, at: words.location + 4, effectiveRange: nil) as? MacBlock)
        XCTAssertEqual(quote.kind, MacBlock.post)
        XCTAssertFalse(quote.first)
        let mark = storage.attribute(.foregroundColor, at: words.location + 2, effectiveRange: nil) as? NSColor
        XCTAssertEqual(mark, .clear, "the quote mark is hidden")
        let last = try XCTUnwrap(storage.attribute(.macBlock, at: line("  > If you").location + 4, effectiveRange: nil) as? MacBlock)
        XCTAssertTrue(last.last, "the card closes on the post's last line")
        XCTAssertNil(storage.attribute(.macBlock, at: line("- After").location, effectiveRange: nil), "the next item is no part of it")
    }
}
