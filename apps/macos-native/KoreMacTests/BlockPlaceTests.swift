import XCTest
@testable import Kore_Native

/// Where Undo finds the block a change was made on, once the note has moved.
@MainActor final class BlockPlaceTests: XCTestCase {
    private let block = "```collection\ntag: trip\n```"

    func testTheNearestOfTwoEqualBlocks() {
        let text = "\(block)\n\nWords in between.\n\n\(block)\n" as NSString
        let second = text.range(of: block, options: .backwards)
        XCTAssertEqual(MacNoteTextView.find(block, near: 0, in: text)?.location, 0)
        XCTAssertEqual(MacNoteTextView.find(block, near: second.location - 3, in: text), second)
        XCTAssertEqual(MacNoteTextView.find(block, near: second.location + 40, in: text), second)
    }

    func testABlockThatIsGone() {
        XCTAssertNil(MacNoteTextView.find(block, near: 4, in: "Only words.\n"))
    }

    func testABlockTakenOutGoesBackAtTheStartOfItsLine() {
        let text = "One\nTwo lines\n" as NSString
        XCTAssertEqual(MacNoteTextView.find("", near: 7, in: text), NSRange(location: 4, length: 0))
        XCTAssertEqual(MacNoteTextView.find("", near: 99, in: text), NSRange(location: text.length, length: 0))
    }
}
