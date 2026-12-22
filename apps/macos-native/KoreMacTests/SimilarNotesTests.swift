import XCTest
@testable import Kore_Native

/// Similar notes reads the whole note, not its first line, and a chat's
/// source rows keep a path with brackets whole.
final class SimilarNotesTests: XCTestCase {
    func testSeedsReachTheParagraphsFurtherDown() {
        let note = NoteSummary(path: "Day.md", title: "Day", preview: "Standup", modified: Date(), folder: "")
        let filler = String(repeating: "standup words ", count: 12)
        let seeds = SemanticIndex.seeds(of: note, body: "\(filler)\n\n\(filler)\n\nProject [[Atlas]] ships Friday\n")
        XCTAssertEqual(seeds.first, "Day. Standup")
        XCTAssertEqual(seeds.last, "Project Atlas ships Friday")
        XCTAssertEqual(seeds.count, 4)
        XCTAssertLessThanOrEqual(SemanticIndex.seeds(of: note, body: String(repeating: filler + "\n", count: 90)).count, 16)
    }

    func testASourcePathKeepsItsBrackets() {
        XCTAssertEqual(ContextSources.paths(in: "Q\n\n(Attached notes: [[Plan (2026)]] (path: Work/Plan (2026).md), [[Ada (x)]] (path: Ada (x).md))"),
                       ["Work/Plan (2026).md", "Ada (x).md"])
    }
}
