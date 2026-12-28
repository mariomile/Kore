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

    /// Move up and down on several blocks, `⟦ ⟧`: past all of the block beside
    /// them, what is under it included, and never out of the item that holds them.
    func testBlocksMovePastAllThatIsUnderTheOneBesideThem() {
        func moved(_ marked: String, up: Bool) -> String? {
            let (text, selection) = NoteKeyCase.parse(marked), note = text as NSString
            let fences = BlockModel.fences(in: note)
            let place = BlockReach.place(past: selection, up: up, in: note) { line in
                BlockModel.isBlank(note.substring(with: line)) ? nil : BlockModel.block(at: line, in: note, fences: fences)
            }
            return place.flatMap { BlockOps.relocate([selection], to: $0, in: note, piece: BlockOps.reindented) }
                .map { note.replacingCharacters(in: $0.edit.range, with: $0.edit.replacement) }
        }
        let trip = "- Trip ^page-ab12cd\n  - Hotel\n    - Room\n"
        XCTAssertEqual(moved("x\n\(trip)⟦- A\n- B\n⟧", up: true), "x\n- A\n- B\n\(trip)")
        XCTAssertEqual(moved("⟦- A\n- B\n⟧\(trip)- C\n", up: false), "\(trip)- A\n- B\n- C\n")
        XCTAssertEqual(moved("- Trip\n  - One\n    - Two\n⟦  - A\n  - B\n⟧", up: true), "- Trip\n  - A\n  - B\n  - One\n    - Two\n")
        XCTAssertNil(moved("- Trip\n⟦  - A\n  - B\n⟧- C\n", up: true), "the page that holds them stays over them")
        XCTAssertNil(moved("- Trip\n⟦  - A\n  - B\n⟧- C\n", up: false))
        XCTAssertEqual(moved("One\n\n⟦Two\n\nThree\n⟧\nFour\n", up: false), "One\n\nFour\n\nTwo\n\nThree\n")
    }

    /// An item set down over another's lines is one of them.
    func testAnItemTakesTheDepthOfItsPlace() throws {
        let note = "- Trip ^page-ab12cd\n  - Hotel\n- A\n  - under\n" as NSString
        let item = note.range(of: "- A\n  - under\n")
        let move = try XCTUnwrap(BlockOps.relocate([item], to: note.range(of: "  - Hotel").location, in: note, piece: BlockOps.reindented))
        XCTAssertEqual(note.replacingCharacters(in: move.edit.range, with: move.edit.replacement), "- Trip ^page-ab12cd\n  - A\n    - under\n  - Hotel\n")
    }
}
