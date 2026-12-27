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

    private func vector(_ first: Float) -> Data { [first, 2, 3].withUnsafeBufferPointer { Data(buffer: $0) } }

    func testVectorsComeBackFromTheirFileAsTheyWere() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("meaning-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.vectors")
        XCTAssertNil(MeaningFile(at: file))
        var kept = MeaningFile(kind: "contextual", notes: [:])
        for n in 0..<50 { kept.notes["Note \(n) è.md"] = .init(modified: Double(n) + 0.25, vector: vector(Float(n))) }
        try kept.write(to: file)
        let first = try Data(contentsOf: file).count
        var read = try XCTUnwrap(MeaningFile(at: file))
        // Written again while the vectors read from the first file are in use.
        read.notes["Note 7 è.md"] = nil
        read.notes["New.md"] = .init(modified: 9, vector: vector(9))
        try read.write(to: file)
        let again = try XCTUnwrap(MeaningFile(at: file))
        XCTAssertEqual(again.kind, "contextual")
        XCTAssertEqual(again.notes.count, 50)
        XCTAssertNil(again.notes["Note 7 è.md"])
        XCTAssertEqual(again.notes["New.md"]?.vector, vector(9))
        for n in 0..<50 where n != 7 {
            XCTAssertEqual(again.notes["Note \(n) è.md"]?.vector, vector(Float(n)))
            XCTAssertEqual(again.notes["Note \(n) è.md"]?.modified, Double(n) + 0.25)
        }
        // Cut short in what was written first, it is no vectors at all.
        try Data(contentsOf: file).prefix(first / 2).write(to: file)
        XCTAssertNil(MeaningFile(at: file))
    }

    func testVectorsKeptByAnOlderVersionAreRead() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("meaning-\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: file) }
        let entry: [String: Any] = ["modified": 4.5, "vector": vector(1)]
        try PropertyListSerialization.data(fromPropertyList: ["kind": "contextual", "notes": ["a.md": entry]], format: .binary, options: 0).write(to: file)
        let read = try XCTUnwrap(MeaningFile(plist: file))
        XCTAssertEqual(read.kind, "contextual")
        XCTAssertEqual(read.notes["a.md"]?.vector, vector(1))
        XCTAssertEqual(read.notes["a.md"]?.modified, 4.5)
    }
}
