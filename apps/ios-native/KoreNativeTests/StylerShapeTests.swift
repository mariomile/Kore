import UIKit
import XCTest
@testable import KoreNative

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
