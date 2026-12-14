import XCTest
@testable import Kore_Native

final class ConflictMarkersTests: XCTestCase {
    private let marked = "# Log\n\nStart.\n\n<<<<<<< Mario's Mac\nA\n=======\nB\n>>>>>>> iPhone\n\nEnd.\n"

    func testPresentNeedsTheWholeBlock() {
        XCTAssertTrue(ConflictMarkers.present(in: marked))
        XCTAssertFalse(ConflictMarkers.present(in: "<<<<<<< a\nx\n"))
        XCTAssertFalse(ConflictMarkers.present(in: "```\n<<<<<<< a\nx\n=======\ny\n>>>>>>> b\n```\n"))
        XCTAssertFalse(ConflictMarkers.present(in: "plain note"))
    }

    func testParseSplitsTextAndBlocks() {
        let parts = ConflictMarkers.parse(marked)
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts[1], .conflict(ours: .init(label: "Mario's Mac", text: "A"), theirs: .init(label: "iPhone", text: "B")))
        XCTAssertEqual(ConflictMarkers.labels(marked)?.ours, "Mario's Mac")
        XCTAssertEqual(ConflictMarkers.labels(marked)?.theirs, "iPhone")
        XCTAssertEqual(ConflictMarkers.blockCount(marked), 1)
    }

    func testResolveKeepsTheChosenSide() {
        XCTAssertEqual(ConflictMarkers.resolve(marked, keep: .ours), "# Log\n\nStart.\n\nA\n\nEnd.\n")
        XCTAssertEqual(ConflictMarkers.resolve(marked, keep: .theirs), "# Log\n\nStart.\n\nB\n\nEnd.\n")
        XCTAssertEqual(ConflictMarkers.resolve(marked, keep: .both), "# Log\n\nStart.\n\nA\nB\n\nEnd.\n")
    }

    func testUnterminatedBlockStaysAsText() {
        let cut = "a\n<<<<<<< x\nb\n=======\nc\n"
        XCTAssertEqual(ConflictMarkers.parse(cut), [.text(cut)])
    }

    func testManyBlocksAndEmptySide() {
        let two = "<<<<<<< a\n=======\nB\n>>>>>>> b\nmid\n<<<<<<< a\nC\n=======\n>>>>>>> b\n"
        XCTAssertEqual(ConflictMarkers.blockCount(two), 2)
        XCTAssertEqual(ConflictMarkers.resolve(two, keep: .ours), "mid\nC\n")
        XCTAssertEqual(ConflictMarkers.resolve(two, keep: .theirs), "B\nmid\n")
    }
}
