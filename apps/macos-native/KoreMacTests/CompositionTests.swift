import AppKit
import XCTest
@testable import Kore_Native

/// Text typed through an input method (Japanese, Chinese, dictation, an
/// accent held down) is not restyled while it is composed: its lines take
/// their style once it commits (MacMarkdownStyler.flushComposition).
@MainActor final class CompositionTests: XCTestCase {
    private func size(_ storage: NSTextStorage, at offset: Int) -> CGFloat {
        (storage.attribute(.font, at: offset, effectiveRange: nil) as? NSFont)?.pointSize ?? 0
    }

    func testLinesWaitForTheCommit() {
        let styler = MacMarkdownStyler()
        styler.titleFromFirstHeading = false
        let storage = NSTextStorage(string: "body\n")
        storage.delegate = styler
        var composing = true
        styler.composing = { composing }

        storage.replaceCharacters(in: NSRange(location: 5, length: 0), with: "## 日本")
        XCTAssertEqual(size(storage, at: 8), size(storage, at: 0), "styled while still composing")

        composing = false
        styler.flushComposition(storage, caret: storage.length)
        XCTAssertGreaterThan(size(storage, at: 8), size(storage, at: 0), "the heading took its style on commit")
    }

    func testNothingHeldWithoutComposition() {
        let styler = MacMarkdownStyler()
        styler.titleFromFirstHeading = false
        let storage = NSTextStorage(string: "body\n")
        storage.delegate = styler
        styler.composing = { false }
        storage.replaceCharacters(in: NSRange(location: 5, length: 0), with: "## Hi")
        XCTAssertGreaterThan(size(storage, at: 8), size(storage, at: 0))
    }
}
