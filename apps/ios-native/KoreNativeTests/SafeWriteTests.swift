import XCTest
@testable import Kore_Native

/// What a write may and may not replace (Astra report 2).
@MainActor
final class SafeWriteTests: XCTestCase {
    private var root: URL!
    private var vault: Vault { Vault(root: root) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("safe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        VaultIndex.forget(root)
        try FileManager.default.removeItem(at: root)
    }

    private func put(_ text: String, at path: String) throws {
        try text.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8)
    }

    func testAFileThatCannotBeReadIsNeverWrittenOver() throws {
        let bytes = Data([0xff, 0xfe, 0xc3, 0x28])
        try bytes.write(to: root.appendingPathComponent("A.md"))
        XCTAssertThrowsError(try vault.save("new", to: "A.md", base: ""))
        XCTAssertThrowsError(try vault.append("line", to: "A.md"))
        XCTAssertThrowsError(try vault.appendBlock("- a", to: "A.md", seed: "seed"))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("A.md")), bytes)
    }

    func testANoteStillInICloudIsNotCreatedAgain() throws {
        try Data().write(to: Vault.evicted(root.appendingPathComponent("A.md")))
        XCTAssertThrowsError(try vault.append("line", to: "A.md"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("A.md").path))
    }

    func testAFileThatAppearsMeanwhileIsReadAndKept() throws {
        var seen: [String?] = []
        try vault.change("sub/A.md") { onDisk in
            if seen.isEmpty {
                try FileManager.default.createDirectory(at: self.root.appendingPathComponent("sub"), withIntermediateDirectories: true)
                try self.put("theirs\n", at: "sub/A.md")
            }
            seen.append(onDisk)
            return (onDisk ?? "") + "ours\n"
        }
        XCTAssertEqual(seen, [nil, "theirs\n"])
        XCTAssertEqual(try vault.read("sub/A.md"), "theirs\nours\n")
    }

    func testAnUndoneMoveTakesTheLinesThatLanded() throws {
        try put("- call\n", at: "Day.md")
        let landing = try vault.appendBlock("- call", to: "Day.md", seed: nil)
        try vault.append("- call", to: "Day.md")
        try vault.append("after", to: "Day.md")
        XCTAssertTrue(try vault.removeBlock(landing, from: "Day.md"))
        XCTAssertEqual(try vault.read("Day.md"), "- call\n- call\nafter\n")
    }

    func testAnUndoneMoveWithTwoCopiesLeftTakesNeither() throws {
        try put("- call\n", at: "Day.md")
        let landing = try vault.appendBlock("- call", to: "Day.md", seed: nil)
        let edited = "new first line\n- call\n- call\n"
        try put(edited, at: "Day.md")
        XCTAssertFalse(try vault.removeBlock(landing, from: "Day.md"))
        XCTAssertEqual(try vault.read("Day.md"), edited)
    }

    func testAMoveToADayAndBack() async throws {
        let store = VaultStore(vault: vault, id: root.lastPathComponent)
        await store.load()
        let day = Date()
        let path = store.daily.path(for: day)
        try FileManager.default.createDirectory(at: root.appendingPathComponent(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try put("- call\n", at: path)
        let landed = await store.moveBlock("- call\n", toDay: day)
        let moved = try XCTUnwrap(landed)
        XCTAssertEqual(try vault.read(path), "- call\n- call\n")
        let back = await store.takeBack(moved)
        XCTAssertTrue(back, "the same line already there doesn't stop the undo")
        XCTAssertEqual(try vault.read(path), "- call\n")
    }

    func testTheLastSaveOfAFileDecides() async {
        let writes = NoteWrites(), file = root.appendingPathComponent("A.md")
        writes.began(file)
        writes.began(file)
        let settled = Task { await writes.settled(file) }
        while writes.waiting == 0 { await Task.yield() }
        // Both end before the wait resumes.
        writes.ended(file, landed: false)
        writes.ended(file, landed: true)
        let saved = await settled.value
        XCTAssertTrue(saved)
        XCTAssertEqual(writes.waiting, 0)
    }

    func testTheNewestTaskScanWins() async throws {
        try put("- [ ] new\n", at: "A.md")
        let store = VaultStore(vault: vault, id: root.lastPathComponent)
        await store.load()
        let gate = DispatchSemaphore(value: 0), started = expectation(description: "the older scan reads")
        let older = Task {
            await store.loadTasks { _ in started.fulfill(); gate.wait(); return [] }
        }
        await fulfillment(of: [started], timeout: 5)
        await store.loadTasks()
        XCTAssertEqual(store.tasks?.count, 1)
        gate.signal()
        await older.value
        XCTAssertEqual(store.tasks?.count, 1, "the older scan never lands")
    }

    func testABaseShowsAnEditedFieldAtOnce() async throws {
        try put("---\nstatus: open\n---\n# One\n", at: "One.md")
        try put("views:\n  - type: table\n    name: All\n    filters: file.ext == \"md\"\n", at: "Pick.base")
        let store = VaultStore(vault: vault, id: root.lastPathComponent)
        await store.load()
        let page = BasePage(path: "Pick.base", store: store)
        await page.load(view: nil)
        let source = page.source(try XCTUnwrap(page.database))
        let before = await TypeSource.values(of: ["One.md"], in: store, source: source)
        XCTAssertEqual(before?["One.md"]?["status"], .string("open"))
        _ = try vault.save("---\nstatus: done\n---\n# One\n", to: "One.md", base: "---\nstatus: open\n---\n# One\n")
        store.noteChangedOnDisk("One.md")
        let after = await TypeSource.values(of: ["One.md"], in: store, source: source)
        XCTAssertEqual(after?["One.md"]?["status"], .string("done"))
    }
}
