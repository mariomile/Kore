import XCTest
@testable import Kore_Native

/// How the Mac reads the kit's answer to `brain.mjs undo`.
final class MemoryUndoTests: XCTestCase {
    func testAnExitZeroIsUndoneAndCountsTheWritesLeft() {
        XCTAssertEqual(MemoryUndo.outcome(status: 0, output: "undid System/memory/episodes/a.md\n", error: ""), .undone(kept: nil))
        XCTAssertEqual(MemoryUndo.outcome(status: 0, output: "note: skipped: x\nundid a.md; 2 write(s) left as they were (commit abc)\n", error: ""), .undone(kept: 2))
    }

    func testAFailureCarriesTheKitsMessage() {
        XCTAssertEqual(MemoryUndo.outcome(status: 2, output: "", error: "error: a.md was already undone\n"), .failed("a.md was already undone"))
        XCTAssertEqual(MemoryUndo.outcome(status: 1, output: "", error: ""), .failed("The memory script stopped (exit 1)."))
    }
}
