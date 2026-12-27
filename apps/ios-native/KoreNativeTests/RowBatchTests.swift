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

    func testAShortListIsDrawnWhole() {
        XCTAssertEqual(RowBatch.rows(of: [3, 3, 3], from: 0, filling: RowBatch.window), 3)
        XCTAssertEqual(RowBatch.rows(of: [], from: 0, filling: RowBatch.window), 0)
        XCTAssertEqual(RowBatch.rows(of: [40], from: 7, filling: RowBatch.slice), 1, "a list that got shorter")
    }
}
