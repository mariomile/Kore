import XCTest
@testable import Kore_Native

/// Undoing a move takes back the lines that landed, never another copy of
/// them (second Astra report, item 3).
final class BlockUndoTests: XCTestCase {
    private var root: URL!
    private var vault: Vault!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("block-undo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        vault = Vault(root: root)
        try "start\n".write(to: vault.url(for: "Target.md"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func set(_ text: String) throws { try text.write(to: vault.url(for: "Target.md"), atomically: true, encoding: .utf8) }

    func testUndoRemovesTheLandedCopyAndKeepsOneAddedLater() throws {
        let landing = try vault.appendBlock("- copy", to: "Target.md", seed: nil)
        try set("start\n- copy\nseparator\n- copy\n")
        XCTAssertTrue(try vault.removeBlock(landing, from: "Target.md"))
        XCTAssertEqual(try vault.read("Target.md"), "start\nseparator\n- copy\n")
    }

    func testTwoCopiesAfterAnEditAboveAreLeftAlone() throws {
        let landing = try vault.appendBlock("- copy", to: "Target.md", seed: nil)
        try set("- copy\nstart edited\n- copy\n")
        XCTAssertFalse(try vault.removeBlock(landing, from: "Target.md"))
        XCTAssertEqual(try vault.read("Target.md"), "- copy\nstart edited\n- copy\n")
    }

    func testTheOneCopyIsTakenBackAfterAnEditAbove() throws {
        let landing = try vault.appendBlock("- copy", to: "Target.md", seed: nil)
        try set("start edited\n- copy\n")
        XCTAssertTrue(try vault.removeBlock(landing, from: "Target.md"))
        XCTAssertEqual(try vault.read("Target.md"), "start edited\n")
    }

    func testAnEditedBlockStays() throws {
        let landing = try vault.appendBlock("- copy", to: "Target.md", seed: nil)
        try set("start\n- copy, edited there\n")
        XCTAssertFalse(try vault.removeBlock(landing, from: "Target.md"))
        XCTAssertEqual(try vault.read("Target.md"), "start\n- copy, edited there\n")
    }

    func testAPartOfALineIsNeverACopy() throws {
        try set("start\nx- copy\n")
        let landing = try vault.appendBlock("- copy", to: "Target.md", seed: nil)
        XCTAssertTrue(try vault.removeBlock(landing, from: "Target.md"))
        XCTAssertEqual(try vault.read("Target.md"), "start\nx- copy\n")
    }
}
