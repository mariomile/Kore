import XCTest
@testable import Kore_Native

/// A note that can't be read is never written over (second Astra report,
/// item 1): only a file that isn't there starts from nothing.
final class VaultWriteSafetyTests: XCTestCase {
    private var root: URL!
    private var vault: Vault!
    private let bad = Data([0xFF, 0xFE, 0x00, 0xFE, 0xFF])

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("write-safety-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        vault = Vault(root: root)
        try bad.write(to: vault.url(for: "Bad.md"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func badIsIntact() throws -> Bool { try Data(contentsOf: vault.url(for: "Bad.md")) == bad }

    func testAppendLeavesBytesItCantReadAlone() throws {
        XCTAssertThrowsError(try vault.append("- x", to: "Bad.md"))
        XCTAssertTrue(try badIsIntact())
    }

    func testAppendBlockLeavesBytesItCantReadAlone() throws {
        XCTAssertThrowsError(try vault.appendBlock("- x", to: "Bad.md", seed: "# Template\n"))
        XCTAssertTrue(try badIsIntact())
    }

    func testSaveLeavesBytesItCantReadAlone() throws {
        XCTAssertThrowsError(try vault.save("x\n", to: "Bad.md", base: ""))
        XCTAssertThrowsError(try vault.saveEdit("x\n", to: "Bad.md", base: ""))
        XCTAssertTrue(try badIsIntact())
    }

    func testTheFirstAppendStillCreatesTheDailyAndItsFolder() throws {
        try vault.append("- one", to: "daily/2026-12-20.md")
        try vault.append("- two", to: "daily/2026-12-20.md")
        XCTAssertEqual(try vault.read("daily/2026-12-20.md"), "- one\n- two\n")
    }

    func testANoteICloudHasNotDownloadedIsNotMissing() throws {
        try Data().write(to: vault.url(for: ".Away.md.icloud"))
        XCTAssertThrowsError(try vault.appendBlock("- x", to: "Away.md", seed: "# Template\n"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.url(for: "Away.md").path), "no template note in its place")
    }

    func testANewNoteThatAppearedMeanwhileIsReadAgain() throws {
        var first = true
        try vault.change("Race.md") { onDisk in
            if first {
                first = false
                XCTAssertNil(onDisk)
                try "theirs\n".write(to: self.vault.url(for: "Race.md"), atomically: true, encoding: .utf8)
                return "mine\n"
            }
            return (onDisk ?? "") + "mine\n"
        }
        XCTAssertEqual(try vault.read("Race.md"), "theirs\nmine\n")
    }
}
