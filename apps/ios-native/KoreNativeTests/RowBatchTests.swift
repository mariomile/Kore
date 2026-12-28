import XCTest
@testable import Kore_Native

/// How many rows of a long list are drawn at a time (`BatchedRows`).
final class RowBatchTests: XCTestCase {
    func testABatchFillsItsRoomWithWholeRows() {
        let weights = Array(repeating: RowBatch.weight(lines: 8), count: 60)
        XCTAssertEqual(RowBatch.rows(of: weights, from: 0, filling: RowBatch.window), 5)
        XCTAssertEqual(RowBatch.rows(of: weights, from: 5, filling: RowBatch.slice), 6)
        XCTAssertEqual(RowBatch.rows(of: weights, from: 59, filling: RowBatch.slice), 60)
    }

    func testARowToScrollToIsDrawnWithThoseBeforeIt() {
        let weights = Array(repeating: RowBatch.weight(lines: 0), count: 60)
        XCTAssertEqual(RowBatch.shown(of: weights, drawn: 0, upTo: nil), 22)
        XCTAssertEqual(RowBatch.shown(of: weights, drawn: 0, upTo: 50), 51)
        XCTAssertEqual(RowBatch.shown(of: weights, drawn: 30, upTo: 3), 30, "none goes away")
    }

    func testAShortListIsDrawnWhole() {
        XCTAssertEqual(RowBatch.rows(of: [3, 3, 3], from: 0, filling: RowBatch.window), 3)
        XCTAssertEqual(RowBatch.rows(of: [], from: 0, filling: RowBatch.window), 0)
        XCTAssertEqual(RowBatch.rows(of: [40], from: 7, filling: RowBatch.slice), 1, "a list that got shorter")
    }
}
