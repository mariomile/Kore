import XCTest
@testable import Kore_Native

/// Tauri #984: the one path rule, checked against the corpus TypeScript and
/// Rust are pinned by (fixtures/graph-path-classification.json).
final class VaultPathTests: XCTestCase {
    private struct Row: Decodable { let path: String; let kind: String? }

    func testEveryFixturePathClassifiesAsKoreDoes() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("fixtures/graph-path-classification.json")
        let rows = try JSONDecoder().decode([Row].self, from: Data(contentsOf: fixture))
        XCTAssertGreaterThan(rows.count, 1000)
        var wrong: [String] = []
        for row in rows where VaultPath.classify(row.path)?.rawValue != row.kind {
            wrong.append("\(row.path.debugDescription): \(String(describing: VaultPath.classify(row.path)?.rawValue)) ≠ \(String(describing: row.kind))")
        }
        XCTAssertTrue(wrong.isEmpty, wrong.prefix(20).joined(separator: "\n"))
    }

    func testAssetsHoldNotesButNotDescriptions() {
        XCTAssertEqual(VaultPath.classify("assets/caption.md"), .note)
        XCTAssertEqual(VaultPath.classify("audio-memos/transcript.md"), .note)
        XCTAssertNil(VaultPath.classify("assets/photo.png.kore.md"))
        XCTAssertNil(VaultPath.classify("Assets/scans/lease.pdf.kore.md"))
        XCTAssertEqual(VaultPath.classify("notes/plan.kore.md"), .note)
        XCTAssertEqual(VaultPath.classify("assets/lease.pdf"), .attachment)
    }
}
