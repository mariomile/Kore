import XCTest
@testable import Kore_Native

/// ⇧↑↓ on selected blocks: one whole block a press, away from the block Esc
/// picked and back to it, over the empty lines between.
final class BlockReachTests: XCTestCase {
    private let text = "keep\n\none\n\n\ntwo" as NSString

    private func line(_ word: String) -> NSRange { text.lineRange(for: text.range(of: word)) }

    private func step(_ range: NSRange, _ anchor: BlockReach.Anchor?, up: Bool) -> (range: NSRange, anchor: BlockReach.Anchor)? {
        BlockReach.step(from: range, anchor: anchor, up: up, in: text) { line in
            BlockModel.isBlank(self.text.substring(with: line)) ? nil : line
        }
    }

    func testUpGrowsPastEmptyLinesAndDownGivesTheBlockBack() throws {
        let two = line("two"), one = line("one")
        let grown = try XCTUnwrap(step(two, nil, up: true))
        XCTAssertEqual(grown.range, NSUnionRange(one, two))
        XCTAssertEqual(grown.anchor, .bottom)
        let all = try XCTUnwrap(step(grown.range, grown.anchor, up: true))
        XCTAssertEqual(all.range, NSRange(location: 0, length: text.length))
        XCTAssertNil(step(all.range, all.anchor, up: true), "nothing above the first block")
        let back = try XCTUnwrap(step(all.range, all.anchor, up: false))
        XCTAssertEqual(back.range, grown.range)
        XCTAssertEqual(try XCTUnwrap(step(back.range, back.anchor, up: false)).range, two)
    }

    func testDownGrowsFromTheTopAndUpGivesItBack() throws {
        let keep = line("keep"), one = line("one")
        let grown = try XCTUnwrap(step(keep, nil, up: false))
        XCTAssertEqual(grown.range, NSUnionRange(keep, one))
        XCTAssertEqual(try XCTUnwrap(step(grown.range, grown.anchor, up: true)).range, keep)
    }

    /// Blocks picked with no end known to stay: a press grows them its way.
    func testWithoutAnAnchorASelectionGrows() throws {
        let one = line("one"), two = line("two")
        XCTAssertEqual(try XCTUnwrap(step(NSUnionRange(one, two), nil, up: true)).range.location, 0)
    }
}
