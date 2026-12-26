import XCTest
@testable import Kore_Native

/// The editor's save against another writer: separate lines merge, the same
/// lines changed two ways keep this side and hand theirs back, and nothing
/// ever writes a conflict copy (Kore #568).
final class NoteSaveTests: XCTestCase {
    private var root: URL!
    private var vault: Vault!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("note-save-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        vault = Vault(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ text: String) throws {
        try text.write(to: vault.url(for: "Note.md"), atomically: true, encoding: .utf8)
    }

    private func files() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
    }

    func testClashesOnlyWhenTheSameLinesChangeTwoWays() {
        let base = "one\ntwo\nthree\n"
        XCTAssertFalse(NoteMerge.clashes(base: base, ours: "one!\ntwo\nthree\n", theirs: "one\ntwo\nthree!\n"))
        XCTAssertFalse(NoteMerge.clashes(base: base, ours: "one\ntwo!\nthree\n", theirs: "one\ntwo!\nthree\n"))
        XCTAssertTrue(NoteMerge.clashes(base: base, ours: "one\nmine\nthree\n", theirs: "one\ntheirs\nthree\n"))
        // Only the frontmatter differs: the newer side wins without asking.
        XCTAssertFalse(NoteMerge.clashes(base: "---\na: 1\n---\nbody\n", ours: "---\na: 2\n---\nbody\n", theirs: "---\na: 3\n---\nbody\n"))
    }

    /// The main thread may be waiting for this save's locks (a link written
    /// into a note as it saves): no one who hears of a write may make the
    /// save wait for the main thread, or the app stops for good.
    @MainActor func testASaveNeverWaitsForTheMainThread() throws {
        let heard = expectation(description: "heard of on the main thread")
        let observer = Vault.onWrote(under: root) { path in
            XCTAssertEqual(path, "Note.md")
            heard.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        try write("one\n")
        let done = DispatchSemaphore(value: 0)
        let vault = vault!
        DispatchQueue.global(qos: .userInitiated).async {
            _ = try? vault.saveEdit("one\ntwo\n", to: "Note.md", base: "one\n")
            done.signal()
        }
        XCTAssertEqual(done.wait(timeout: .now() + 5), .success)
        wait(for: [heard], timeout: 5)
    }

    /// Every save fails while the folder is closed: retries and all, the
    /// first one that lands keeps each line typed meanwhile.
    func testSavesQueuedBehindFailedOnesKeepTheirLines() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("save-chain-\(UUID().uuidString)", isDirectory: true)
        let file = root.appendingPathComponent("Note.md")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let vault = Vault(root: root)
        func closed(_ yes: Bool) throws { try FileManager.default.setAttributes([.posixPermissions: yes ? 0o555 : 0o755], ofItemAtPath: root.path) }
        let a = "one\nthree\n", b = "one\ntwo\nthree\n", c = "one\ntwo\nthree\nfour\n", d = "one\ntwo\nthree\nfour\nfive\n"
        // How many writes fail before one lands, and the base the last starts from.
        for failed in [[(b, a)], [(b, a), (c, b)], [(b, a), (b, a), (c, b)], [(b, a), (c, b), (c, b)]] {
            try a.write(to: file, atomically: true, encoding: .utf8)
            let chain = NoteSaveChain()
            try closed(true)
            for (text, base) in failed { XCTAssertThrowsError(try chain.save(text, to: "Note.md", base: base, in: vault)) }
            try closed(false)
            XCTAssertEqual(chain.kept, a)
            XCTAssertEqual(try chain.save(d, to: "Note.md", base: b, in: vault), .saved)
            XCTAssertNil(chain.kept)
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), d, "\(failed.count) failed")
        }
    }

    /// Another device moved the note, and changed it, as a save was on its
    /// way: that save makes the old file again, and the next one takes its
    /// words to where the note is.
    func testWordsSavedAtAPathTheNoteLeftGoOnWithIt() throws {
        try write("one\n")
        let chain = NoteSaveChain()
        try rename("Note.md", to: "Moved.md")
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
        try write("one\n")
        let chain = NoteSaveChain()
        try rename("Note.md", to: "Moved.md")
        _ = try chain.save("one\ntwo\n", to: "Note.md", base: "one\n", in: vault)
        try "another note\n".write(to: vault.url(for: "Note.md"), atomically: true, encoding: .utf8)
        _ = try chain.save("one\ntwo\nthree\n", to: "Moved.md", base: "one\ntwo\n", in: vault)
        XCTAssertEqual(try vault.read("Note.md"), "another note\n")
        XCTAssertNil(chain.takeCleared())

        // Brought back once, then renamed as any note: nothing is left at the old name.
        let brought = NoteSaveChain()
        try FileManager.default.removeItem(at: vault.url(for: "Note.md"))
        _ = try brought.save("a\nb\n", to: "Note.md", base: "a\n", in: vault)
        try rename("Note.md", to: "Renamed.md")
        XCTAssertEqual(try brought.save("a\nb\nc\n", to: "Renamed.md", base: "a\nb\n", in: vault), .saved)
        XCTAssertEqual(try vault.read("Renamed.md"), "a\nb\nc\n")
        XCTAssertNil(brought.takeCleared())
        XCTAssertFalse(brought.hasRemade)
    }

    /// The main thread asks what the last save did while the next one is
    /// writing: it hears at once (a block dropped in the note beside it
    /// saved twice in a row and the app stopped for good).
    func testAskingNeverWaitsForAWrite() throws {
        try write("one\n")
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

    private func rename(_ path: String, to new: String) throws {
        try FileManager.default.moveItem(at: vault.url(for: path), to: vault.url(for: new))
    }

    func testUnchangedFileSaves() throws {
        try write("one\n")
        XCTAssertEqual(try vault.saveEdit("one two\n", to: "Note.md", base: "one\n"), .saved)
        XCTAssertEqual(try vault.read("Note.md"), "one two\n")
    }

    func testSeparateLinesMerge() throws {
        try write("one\ntwo\nthree!\n")
        let outcome = try vault.saveEdit("one!\ntwo\nthree\n", to: "Note.md", base: "one\ntwo\nthree\n")
        XCTAssertEqual(outcome, .merged("one!\ntwo\nthree!\n"))
        XCTAssertEqual(try vault.read("Note.md"), "one!\ntwo\nthree!\n")
        XCTAssertEqual(try files(), ["Note.md"])
    }

    func testClashKeepsMineAndHandsTheirsBack() throws {
        try write("one\ntheirs\nthree\n")
        let outcome = try vault.saveEdit("one\nmine\nthree\n", to: "Note.md", base: "one\ntwo\nthree\n")
        XCTAssertEqual(outcome, .clash(theirs: "one\ntheirs\nthree\n"))
        XCTAssertEqual(try vault.read("Note.md"), "one\nmine\nthree\n")
        XCTAssertEqual(try files(), ["Note.md"], "no conflict copy")
    }

    /// Saves from outside the editor (chat tools, capture, Shortcuts, the
    /// share sheet) merge too: no copy file, nothing lost.
    func testPlainSaveMergesInsteadOfACopy() throws {
        try write("one\ntheirs\nthree!\n")
        let outcome = try vault.save("one!\nmine\nthree\n", to: "Note.md", base: "one\ntwo\nthree\n")
        guard case .merged(let merged) = outcome else { return XCTFail("expected a merge, got \(outcome)") }
        XCTAssertEqual(try vault.read("Note.md"), merged)
        XCTAssertTrue(merged.hasPrefix("one!\n") && merged.contains("mine") && merged.contains("theirs") && merged.contains("three!"), "both sides land, got \(merged.debugDescription)")
        XCTAssertEqual(try files(), ["Note.md"], "no conflict copy")
    }

    func testKeepBothPutsMineFirst() {
        let both = NoteMerge.merge(base: "one\ntwo\nthree\n", ours: "one\nmine\nthree\n", theirs: "one\ntheirs\nthree\n", newer: .ours)
        XCTAssertEqual(both, "one\nmine\ntheirs\nthree\n")
    }
}

/// GitHub sync names a binary conflict as Tauri's git merge does.
final class GitHubConflictNameTests: XCTestCase {
    func testConflictCopyNamesMatchTauri() {
        XCTAssertEqual(ConflictCopy.path("assets/img.png"), "assets/img (conflict).png")
        XCTAssertEqual(ConflictCopy.path("assets.v1/img"), "assets.v1/img (conflict)")
        XCTAssertEqual(ConflictCopy.path("assets.v1/img.png"), "assets.v1/img (conflict).png")
        XCTAssertEqual(ConflictCopy.path("topfile.bin"), "topfile (conflict).bin")
        XCTAssertEqual(ConflictCopy.path("noext"), "noext (conflict)")
        XCTAssertEqual(ConflictCopy.path("assets/.hidden"), "assets/.hidden (conflict)")
    }
}
