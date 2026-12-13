import XCTest
@testable import Kore_Native

/// A Kore Cloud in memory: compare-and-swap writes, the mass-deletion guard,
/// and every path a device sent up.
private actor SafeCloud: CloudNotesAPI {
    struct Row { var source: String?; var version: Int; var seq: Int }
    var rows: [String: Row] = [:]
    var seq = 0
    var deleted: [String] = []
    var pushed: [String: String?] = [:]

    func put(_ path: String, _ source: String?) {
        seq += 1
        rows[path] = Row(source: source, version: (rows[path]?.version ?? 0) + 1, seq: seq)
    }

    func text(_ path: String) -> String? { rows[path]?.source }
    var live: [String] { rows.filter { $0.value.source != nil }.map(\.key).sorted() }

    func changes(since: Int, limit: Int) async throws -> CloudChangePage {
        let changes = rows.filter { $0.value.seq > since }.sorted { $0.value.seq < $1.value.seq }
            .map { CloudChange(path: $0.key, source: $0.value.source, version: $0.value.version, seq: $0.value.seq, author: nil) }
        return CloudChangePage(changes: changes, cursor: seq, more: false)
    }

    func push(_ writes: [CloudWrite], confirmDeletions: Bool) async throws -> CloudPushResult {
        var results: [CloudWriteResult] = []
        var held = 0
        for write in writes {
            pushed[write.path] = write.source
            let row = rows[write.path]
            let current = row?.version ?? 0
            guard current == write.baseVersion || (row?.source == nil && write.baseVersion == 0) else {
                results.append(.conflict(version: current, source: row?.source))
                continue
            }
            if write.source == nil, !confirmDeletions, CloudSyncEngine.isMassDeletion(deleted.count + held + 1, live.count) {
                held += 1
                results.append(.rejected(reason: CloudClient.massDeletion))
                continue
            }
            if write.source == nil { deleted.append(write.path) }
            seq += 1
            rows[write.path] = Row(source: write.source, version: current + 1, seq: seq)
            results.append(.ok(version: current + 1))
        }
        return CloudPushResult(results: results, paused: held > 0 ? .init(deleted: held, tracked: live.count) : nil)
    }
}

/// Kore Cloud on this iPhone never loses a note (Mario, 2026-12-13: "non
/// perdere mai le note"): each test is one way the audit found to lose or
/// leak writing, and what happens now.
final class SyncSafetyTests: XCTestCase {
    private var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("safety-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp.appendingPathComponent("vault"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temp)
    }

    private var vault: Vault { Vault(root: temp.appendingPathComponent("vault", isDirectory: true)) }

    private func engine(_ cloud: SafeCloud) -> CloudSyncEngine {
        CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: temp.appendingPathComponent("state", isDirectory: true)))
    }

    private func write(_ path: String, _ text: String) throws {
        let url = vault.url(for: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func read(_ path: String) -> String? { try? String(contentsOf: vault.url(for: path), encoding: .utf8) }

    private func files(prefix: String) -> [String] {
        vault.markdownPaths().map(\.path).filter { $0.hasPrefix(prefix) }.sorted()
    }

    /// Made private here, edited on the Mac before the iPhone pushed: the
    /// private text stays, never sent; the Mac's edit is kept as a conflict copy.
    func testAPrivateNoteIsNeverWrittenOverByAConflict() async throws {
        let cloud = SafeCloud()
        try write("Plan.md", "# Plan\n\nShared.\n")
        _ = try await engine(cloud).sync()
        let secret = "---\nprivate: true\n---\n# Plan\n\nMy secret.\n"
        try write("Plan.md", secret)
        await cloud.put("Plan.md", "# Plan\n\nShared, edited on the Mac.\n")

        _ = try await engine(cloud).sync()
        XCTAssertEqual(read("Plan.md"), secret)
        let copies = files(prefix: "Plan (conflict ")
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(read(copies[0]), "# Plan\n\nShared, edited on the Mac.\n")
        let inCloud = await cloud.text("Plan.md")
        XCTAssertNil(inCloud, "a private note leaves Kore Cloud")
        let sent = await cloud.pushed
        XCTAssertFalse(sent.values.contains { $0?.contains("My secret") == true })
    }

    /// A private note here, a note of the same name from another device: the
    /// private one is never merged with it, written over, or sent.
    func testAPrivateNoteNeverMergesWithACloudNoteOfTheSameName() async throws {
        let cloud = SafeCloud()
        await cloud.put("Seed.md", "# Seed\n")
        _ = try await engine(cloud).sync() // joined: cursor past 0
        let secret = "---\nprivate: true\ntags: me\n---\n# Diary\n\nOnly here.\n"
        try write("Diary.md", secret)
        await cloud.put("Diary.md", "---\ntags: work\n---\n# Diary\n\nFrom the Mac.\n")

        _ = try await engine(cloud).sync()
        _ = try await engine(cloud).sync()
        XCTAssertEqual(read("Diary.md"), secret)
        let sent = await cloud.pushed
        XCTAssertFalse(sent.values.contains { $0?.contains("Only here") == true })
        let theirs = await cloud.text("Diary.md")
        XCTAssertEqual(theirs, "---\ntags: work\n---\n# Diary\n\nFrom the Mac.\n")
    }

    /// Two edits that can't be merged (one holds conflict markers): neither
    /// is lost. This iPhone's text goes up, Kore Cloud's is kept beside it.
    func testTextsThatCantMergeKeepBoth() async throws {
        let cloud = SafeCloud()
        try write("Log.md", "# Log\n\nStart.\n")
        _ = try await engine(cloud).sync()
        let mine = "# Log\n\nStart.\n\n<<<<<<< ours\nA\n=======\nB\n>>>>>>> theirs\n"
        try write("Log.md", mine)
        await cloud.put("Log.md", "# Log\n\nStart, and the Mac's line.\n")

        _ = try await engine(cloud).sync()
        let copies = files(prefix: "Log (conflict ")
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(read(copies[0]), "# Log\n\nStart, and the Mac's line.\n")
        _ = try await engine(cloud).sync()
        let inCloud = await cloud.live
        XCTAssertTrue(inCloud.contains(copies[0]), "the copy syncs like any note")
        let logText = await cloud.text("Log.md")
        XCTAssertEqual(logText, mine)
    }

    /// Reconnected with a fresh record: Kore Cloud's tombstones would trash
    /// 30 notes still here. That pauses and asks; nothing moves until a yes.
    func testAFreshRecordThatWouldTrashManyNotesPausesFirst() async throws {
        let cloud = SafeCloud()
        for n in 1...30 {
            await cloud.put("Old \(n).md", "# Old \(n)\n")
            await cloud.put("Old \(n).md", nil)
        }
        for n in 1...20 { await cloud.put("Kept \(n).md", "# Kept \(n)\n") }
        for n in 1...30 { try write("Old \(n).md", "# Old \(n)\n\nStill wanted here.\n") }

        let paused = try await engine(cloud).sync()
        guard case .incoming(let deleted, _) = paused else { return XCTFail("expected an incoming pause, got \(String(describing: paused))") }
        XCTAssertEqual(deleted, 30)
        XCTAssertEqual(files(prefix: "Old ").count, 30)
        let none = await cloud.deleted
        XCTAssertEqual(none, [])

        _ = try await engine(cloud).sync(confirmDeletions: true)
        XCTAssertEqual(files(prefix: "Old ").count, 0)
        let trash = vault.root.appendingPathComponent(".trash")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path).filter { $0.hasPrefix("Old ") }.count, 30)
    }

    /// A change that lands while its note can't be read is applied once it
    /// can, not skipped forever behind the cursor.
    func testAChangeForAnUnreadableNoteIsAppliedLater() async throws {
        let cloud = SafeCloud()
        try write("Draft.md", "# Draft\n")
        _ = try await engine(cloud).sync()
        try Data([0xFF, 0xFE, 0xFD]).write(to: vault.url(for: "Draft.md"))
        await cloud.put("Draft.md", "# Draft\n\nFrom the Mac.\n")
        _ = try await engine(cloud).sync()
        XCTAssertNil(read("Draft.md"), "left alone while unreadable")

        try write("Draft.md", "# Draft\n")
        _ = try await engine(cloud).sync()
        XCTAssertEqual(read("Draft.md"), "# Draft\n\nFrom the Mac.\n")
    }

    /// A yes deletes exactly the notes the pause listed: 30 more that went
    /// missing after it was shown are held again, never swept along.
    func testAYesDeletesOnlyTheNotesShown() async throws {
        let cloud = SafeCloud()
        for n in 1...100 { try write("Note \(n).md", "# Note \(n)\n") }
        _ = try await engine(cloud).sync()
        for n in 1...30 { try FileManager.default.removeItem(at: vault.url(for: "Note \(n).md")) }
        let paused = try await engine(cloud).sync()
        guard case .outgoing(_, _, let shown) = paused else { return XCTFail("expected an outgoing pause") }
        XCTAssertEqual(shown.count, 30)

        for n in 31...60 { try FileManager.default.removeItem(at: vault.url(for: "Note \(n).md")) }
        let again = try await engine(cloud).sync(confirmDeletions: true)
        let deleted = await cloud.deleted
        XCTAssertEqual(Set(deleted), Set(shown))
        guard case .outgoing(_, _, let heldNow) = again else { return XCTFail("the 30 new ones pause again") }
        XCTAssertEqual(Set(heldNow), Set((31...60).map { "Note \($0).md" }))
    }
}
