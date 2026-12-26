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

    /// Another device moved the note, and changed it, as a save was on its
    /// way: that save makes the old file again, and the next one takes its
    /// words to where the note is.
    func testWordsSavedAtAPathTheNoteLeftGoOnWithIt() throws {
        let chain = NoteSaveChain()
        try move("Note.md", to: "Moved.md")
        try "zero\none\n".write(to: vault.url(for: "Moved.md"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try chain.save("one\ntwo\n", to: "Note.md", base: "one\n", in: vault), .saved)
        XCTAssertEqual(try chain.save("one\ntwo\nthree\n", to: "Note.md", base: "one\ntwo\n", in: vault), .saved)
        XCTAssertTrue(chain.hasRemade)
        XCTAssertEqual(try vault.read("Note.md"), "one\ntwo\nthree\n", "on disk all the while")

        XCTAssertEqual(try chain.save("one\ntwo\nthree\n", to: "Moved.md", base: "one\ntwo\nthree\n", in: vault), .merged("zero\none\ntwo\nthree\n"))
        XCTAssertEqual(try vault.read("Moved.md"), "zero\none\ntwo\nthree\n")
        XCTAssertFalse(Vault.present(vault.url(for: "Note.md")), "no copy at the old name")
        XCTAssertEqual(try vault.read(".trash/Note.md"), "one\ntwo\nthree\n", "to be found again all the same")
        XCTAssertEqual(chain.takeCleared(), "Note.md")
        XCTAssertNil(chain.takeCleared(), "told once")
        XCTAssertFalse(chain.hasRemade)
    }

    /// The file made again is someone else's by now, or the very note under
    /// its new name: it stays.
    func testOnlyItsOwnCopyGoes() throws {
        let chain = NoteSaveChain()
        try move("Note.md", to: "Moved.md")
        _ = try chain.save("one\ntwo\n", to: "Note.md", base: "one\n", in: vault)
        try "another note\n".write(to: vault.url(for: "Note.md"), atomically: true, encoding: .utf8)
        _ = try chain.save("one\ntwo\nthree\n", to: "Moved.md", base: "one\ntwo\n", in: vault)
        XCTAssertEqual(try vault.read("Note.md"), "another note\n")
        XCTAssertNil(chain.takeCleared())

        // Brought back once, then renamed as any note: nothing is left at the old name.
        let brought = NoteSaveChain()
        try FileManager.default.removeItem(at: vault.url(for: "Note.md"))
        _ = try brought.save("a\nb\n", to: "Note.md", base: "a\n", in: vault)
        try move("Note.md", to: "Renamed.md")
        XCTAssertEqual(try brought.save("a\nb\nc\n", to: "Renamed.md", base: "a\nb\n", in: vault), .saved)
        XCTAssertEqual(try vault.read("Renamed.md"), "a\nb\nc\n")
        XCTAssertNil(brought.takeCleared())
        XCTAssertFalse(brought.hasRemade)
    }

    /// The main thread asks what the last save did while the next one is
    /// writing: it hears at once (a block dropped in the note beside it
    /// saved twice in a row and the app stopped for good).
    func testAskingNeverWaitsForAWrite() throws {
        let chain = NoteSaveChain()
        var asked: DispatchTimeoutResult?
        let observer = NotificationCenter.default.addObserver(forName: .koreVaultWrote, object: nil, queue: nil) { _ in
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInitiated).async {
                _ = (chain.takeCleared(), chain.hasRemade, chain.kept)
                done.signal()
            }
            asked = done.wait(timeout: .now() + 5)
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        XCTAssertEqual(try chain.save("one\ntwo\n", to: "Note.md", base: "one\n", in: vault), .saved)
        XCTAssertEqual(asked, .success)
    }

    /// Quitting stops the main thread until the last save is on disk: no
    /// one who hears of writes may make that save wait for the main thread.
    @MainActor func testASaveNeverWaitsForTheMainThread() throws {
        AssetOCR.watch(root)
        let heard = expectation(description: "heard of on the main thread")
        let observer = Vault.onWrote(under: root) { path in
            XCTAssertEqual(path, "Note.md")
            heard.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let done = DispatchSemaphore(value: 0)
        let vault = vault!
        DispatchQueue.global(qos: .userInitiated).async {
            _ = try? vault.saveEdit("one\ntwo\n", to: "Note.md", base: "one\n")
            done.signal()
        }
        XCTAssertEqual(done.wait(timeout: .now() + 5), .success)
        wait(for: [heard], timeout: 5)
    }

    private func move(_ path: String, to new: String) throws {
        try FileManager.default.moveItem(at: vault.url(for: path), to: vault.url(for: new))
    }
}
