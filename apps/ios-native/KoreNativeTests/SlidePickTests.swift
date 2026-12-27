import XCTest
@testable import Kore_Native

/// What a finger sliding along the blocks' rings selects (`SlidePick`):
/// five rows of ten letters, the second holding the third under it.
final class SlidePickTests: XCTestCase {
    private func block(_ row: Int) -> NSRange { NSRange(location: row, length: row == 10 ? 20 : 10) }
    private var rows: [NSRange] { [0, 10, 20, 30, 40].map(block) }

    /// The starts selected after the finger lands on `anchor` and goes over each of `path`.
    private func slid(from anchor: Int, over path: [Int], selected before: [Int] = []) -> [Int] {
        var pick = SlidePick(before: before.map(block), anchor: anchor)
        var now = before
        for row in path { now = pick.reach(row, among: rows).map(\.location) }
        return now
    }

    func testEveryRowPassedJoins() {
        XCTAssertEqual(slid(from: 0, over: [0]), [0], "the one it lands on")
        XCTAssertEqual(slid(from: 30, over: [40]), [30, 40])
        XCTAssertEqual(slid(from: 40, over: [30]), [30, 40], "upward too")
        XCTAssertEqual(slid(from: 0, over: [40]), [0, 10, 30, 40], "a fast finger skips none; one inside another counts once")
        XCTAssertEqual(slid(from: 20, over: [10]), [10], "the block that holds it takes over")
    }

    func testSlidingBackLeavesARowAsItWas() {
        XCTAssertEqual(slid(from: 0, over: [40, 10]), [0, 10])
        XCTAssertEqual(slid(from: 10, over: [40, 0]), [0, 10], "past where it landed, it goes on the other way")
        XCTAssertEqual(slid(from: 0, over: [40, 0], selected: [40]), [0, 40], "one selected before stays")
    }

    func testFromASelectedBlockItGoesOnSelecting() {
        XCTAssertEqual(slid(from: 0, over: [0], selected: [0]), [0], "nothing changes until it leaves the block")
        XCTAssertEqual(slid(from: 0, over: [40], selected: [0]), [0, 10, 30, 40])
        XCTAssertEqual(slid(from: 10, over: [20], selected: [10]), [10], "a line in the block is the block's")
        XCTAssertEqual(slid(from: 0, over: [40], selected: [0, 40]), [0, 10, 30, 40])
    }

    func testFromASelectedBlockToASelectedOneItUnselects() {
        XCTAssertEqual(slid(from: 0, over: [10], selected: [0, 10, 30, 40]), [30, 40])
        XCTAssertEqual(slid(from: 40, over: [20], selected: [0, 10, 30, 40]), [0], "a line of a block takes the whole block out")
        XCTAssertEqual(slid(from: 0, over: [40, 10], selected: [0, 10, 30, 40]), [30, 40], "and sliding back gives back the rest")
    }

    func testAFingerThatNeverLeftASelectedBlockIsATap() {
        var pick = SlidePick(before: [block(0), block(30)], anchor: 0)
        _ = pick.reach(0, among: rows)
        XCTAssertEqual(pick.lifted?.map(\.location), [30])
        _ = pick.reach(10, among: rows)
        XCTAssertNil(pick.lifted, "it slid: what it picked stays")
        var fresh = SlidePick(before: [], anchor: 0)
        _ = fresh.reach(0, among: rows)
        XCTAssertNil(fresh.lifted, "the block it selected stays")
    }
}
