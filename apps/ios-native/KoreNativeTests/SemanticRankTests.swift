import XCTest
@testable import Kore_Native

/// Semantic search keeps only the best few without sorting every note, in
/// one order whatever the cache's (Astra report 11), and a cache that only
/// lost notes still counts as changed.
final class SemanticRankTests: XCTestCase {
    private func sorted(_ scored: [(String, Float)], _ limit: Int) -> [String] {
        Array(scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.prefix(limit).map(\.0))
    }

    func testBestMatchesAFullSortTiesIncluded() {
        for round in 0..<30 {
            let scored = (0..<(round * 41 + 3)).map { ("n\($0 % 53)-\($0).md", Float(Int.random(in: 0..<6)) / 5) }
            for limit in [0, 1, 8, 12] {
                var best = SemanticIndex.Best(limit: limit)
                for item in scored.shuffled() { best.offer(item.0, item.1) }
                XCTAssertEqual(best.paths, sorted(scored, limit), "round \(round) limit \(limit)")
            }
        }
    }

    func testFewerCandidatesThanTheLimit() {
        var best = SemanticIndex.Best(limit: 8)
        best.offer("b.md", 0.5)
        best.offer("a.md", 0.5)
        best.offer("c.md", 0.9)
        XCTAssertEqual(best.paths, ["c.md", "a.md", "b.md"])
        XCTAssertEqual(SemanticIndex.Best(limit: 8).paths, [])
    }

    func testPruningCountsTheNotesItDrops() {
        var cache = ["a.md": 1, "b.md": 2, "Private/c.md": 3]
        XCTAssertEqual(SemanticIndex.prune(&cache, keeping: ["a.md"]), 2)
        XCTAssertEqual(cache, ["a.md": 1])
        XCTAssertEqual(SemanticIndex.prune(&cache, keeping: ["a.md"]), 0)
    }
}
