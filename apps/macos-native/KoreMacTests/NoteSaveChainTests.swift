import XCTest
@testable import Kore_Native

/// Saves queued behind one that failed (Astra report 10): the file still
/// holds the older text, and the next save must start from it instead of
/// merging the failed write's lines away.
final class NoteSaveChainTests: XCTestCase {
    private var root: URL!
    private var vault: Vault!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("save-chain-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        vault = Vault(root: root)
        try "one\n".write(to: vault.url(for: "Note.md"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        try? FileManager.default.removeItem(at: root)
    }

    /// The folder refuses writes while `body` runs.
    private func readOnly(_ body: () throws -> Void) rethrows {
        try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
        try body()
    }

    func testASaveAfterAFailedOneKeepsItsLines() throws {
        let chain = NoteSaveChain()
        try readOnly { XCTAssertThrowsError(try chain.save("one\ntwo\n", to: "Note.md", base: "one\n", in: vault)) }
        XCTAssertEqual(try chain.save("one\ntwo\nthree\n", to: "Note.md", base: "one\ntwo\n", in: vault), .saved)
        XCTAssertEqual(try vault.read("Note.md"), "one\ntwo\nthree\n")
    }

    func testFailuresInARowAllStartFromTheFile() throws {
        let chain = NoteSaveChain()
        try readOnly {
            XCTAssertThrowsError(try chain.save("one\ntwo\n", to: "Note.md", base: "one\n", in: vault))
            XCTAssertThrowsError(try chain.save("one\ntwo\nthree\n", to: "Note.md", base: "one\ntwo\n", in: vault))
        }
        XCTAssertEqual(try chain.save("one\ntwo\nthree\nfour\n", to: "Note.md", base: "one\ntwo\nthree\n", in: vault), .saved)
        XCTAssertEqual(try vault.read("Note.md"), "one\ntwo\nthree\nfour\n")
    }

    func testAnotherWritersLinesStillMergeAfterARetry() throws {
        let chain = NoteSaveChain()
        try readOnly { XCTAssertThrowsError(try chain.save("one\ntwo\n", to: "Note.md", base: "one\n", in: vault)) }
        try "zero\none\n".write(to: vault.url(for: "Note.md"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try chain.save("one\ntwo\nthree\n", to: "Note.md", base: "one\ntwo\n", in: vault), .merged("zero\none\ntwo\nthree\n"))
        XCTAssertEqual(try vault.read("Note.md"), "zero\none\ntwo\nthree\n")
    }

    func testASavedWriteLeavesNothingBehind() throws {
        let chain = NoteSaveChain()
        try readOnly { XCTAssertThrowsError(try chain.save("one\ntwo\n", to: "Note.md", base: "one\n", in: vault)) }
        XCTAssertEqual(try chain.save("one\ntwo\n", to: "Note.md", base: "one\n", in: vault), .saved)
        XCTAssertEqual(try chain.save("one\n", to: "Note.md", base: "one\ntwo\n", in: vault), .saved)
        XCTAssertEqual(try vault.read("Note.md"), "one\n")
    }
}
