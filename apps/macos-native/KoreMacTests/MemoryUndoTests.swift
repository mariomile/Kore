import XCTest
@testable import Kore_Native

/// How the Mac reads what the memory kit answers through `kore brain`.
final class MemoryUndoTests: XCTestCase {
    func testAnUndoCountsTheWritesItLeft() {
        XCTAssertNil(MemoryUndo.kept("undid System/memory/episodes/a.md\n"))
        XCTAssertEqual(MemoryUndo.kept("note: skipped: x\nundid a.md; 2 write(s) left as they were (commit abc)\n"), 2)
    }

    func testAFailureCarriesTheKitsMessage() {
        XCTAssertEqual(MemoryKitScript.problem(status: 1, error: "kore: a.md was already undone\n"), .init("a.md was already undone"))
        XCTAssertEqual(MemoryKitScript.problem(status: 1, error: ""), .init("The memory script stopped (exit 1)."))
    }

    func testAnUpdateIsOfferedOnlyWhenKoreShipsANewerKit() throws {
        func update(_ version: String, _ bundled: String) throws -> String? {
            let json = #"{"kit": "cyber-brain", "version": "\#(version)", "script": "s", "trust": "new", "digest": "d", "bundled": "\#(bundled)"}"#
            return try JSONDecoder().decode(MemoryKitScript.Status.self, from: Data(json.utf8)).update
        }
        XCTAssertEqual(try update("0.4", "0.6"), "0.6")
        XCTAssertEqual(try update("0.9", "0.10"), "0.10")
        XCTAssertNil(try update("0.6", "0.6"))
        XCTAssertNil(try update("1.0", "0.6"))
    }
}
