import XCTest
@testable import Kore_Native

/// Selected-block cards on iPhone and Mac: one per block, a seam between
/// two that meet, never one over another.
final class BlockCardsTests: XCTestCase {
    func testTwoCardsThatMeetKeepASeam() {
        let cards = BlockCards.seamed([CGRect(x: 0, y: 0, width: 100, height: 30), CGRect(x: 0, y: 28, width: 100, height: 30)], gap: 4)
        XCTAssertEqual(cards.count, 2, "one card per block")
        XCTAssertEqual(cards[1].minY - cards[0].maxY, 4, accuracy: 0.01, "the seam is the gap")
        XCTAssertEqual(cards[0].minY, 0, "the top card keeps its top")
        XCTAssertEqual(cards[1].maxY, 58, accuracy: 0.01, "the bottom card keeps its bottom")
    }

    func testCardsApartStayAsTheyAre() {
        let apart = [CGRect(x: 0, y: 0, width: 100, height: 30), CGRect(x: 0, y: 60, width: 100, height: 30)]
        XCTAssertEqual(BlockCards.seamed(apart, gap: 4), apart, "cards with room between them are left alone")
    }
}
