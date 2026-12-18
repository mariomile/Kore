import XCTest
@testable import Kore_Native

/// Tauri's semantic.excludeFolders keeps folders out of search by meaning.
final class SemanticExclusionsTests: XCTestCase {
    func testExcludedFoldersStayOutAndTheRestOfTheFileIsKept() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sem-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try #"{"daily":{"folder":"daily"},"semantic":{"excludeFolders":["/Private/","Archive"," "]}}"#
            .write(to: root.appendingPathComponent(".kore.json"), atomically: true, encoding: .utf8)
        XCTAssertEqual(SemanticExclusions.excluded(root: root), ["Archive", "Private"])
        XCTAssertTrue(SemanticExclusions.isExcluded("Private/a.md", ["Private"]))
        XCTAssertFalse(SemanticExclusions.isExcluded("Privateer.md", ["Private"]))

        try SemanticExclusions.setExcluded(["Work/"], root: root)
        let file = try ConnectorSettingsStore.readVaultFile(root: root)
        XCTAssertEqual((file["semantic"] as? [String: Any])?["excludeFolders"] as? [String], ["Work"])
        XCTAssertNotNil(file["daily"], "other keys are kept")
    }
}
