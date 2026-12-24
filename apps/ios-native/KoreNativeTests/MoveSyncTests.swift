import XCTest
@testable import Kore_Native

/// A Kore Cloud in memory that pairs moves as Worker 0.8.7 does: in one push,
/// a deletion and a creation of a path new to it with the same file name are
/// a move, never held, and the tombstone says where the note went.
private actor MoveCloud: CloudNotesAPI {
    struct Row { var source: String?; var version: Int; var seq: Int; var movedTo: String? }
    var rows: [String: Row] = [:]
    var seq = 0
    /// Deletions that were not moves, as the Worker's hourly count sees them.
    var lost = 0
    var pushes: [[CloudWrite]] = []

    func put(_ path: String, _ source: String?, movedTo: String? = nil) {
        seq += 1
        rows[path] = Row(source: source, version: (rows[path]?.version ?? 0) + 1, seq: seq, movedTo: movedTo)
    }

    var live: [String] { rows.filter { $0.value.source != nil }.map(\.key).sorted() }

    func changes(since: Int, limit: Int) async throws -> CloudChangePage {
        let all = rows.filter { $0.value.seq > since }.sorted { $0.value.seq < $1.value.seq }
        let page = Array(all.prefix(limit))
        let changes = page.map {
            CloudChange(path: $0.key, source: $0.value.source, version: $0.value.version, seq: $0.value.seq, author: nil, movedTo: $0.value.movedTo)
        }
        return CloudChangePage(changes: changes, cursor: page.last?.value.seq ?? since, more: all.count > page.count)
    }

    func push(_ writes: [CloudWrite], confirmDeletions: Bool) async throws -> CloudPushResult {
        pushes.append(writes)
        let moves = CloudMoves.pair(
            deleted: writes.filter { $0.source == nil }.map(\.path),
            created: writes.filter { $0.source != nil && rows[$0.path]?.source == nil }.map(\.path)
        )
        var results: [CloudWriteResult] = []
        var held = 0
        for write in writes {
            let row = rows[write.path]
            let current = row?.version ?? 0
            guard current == write.baseVersion || (row?.source == nil && write.baseVersion == 0) else {
                results.append(.conflict(version: current, source: row?.source))
                continue
            }
            let movedTo = write.source == nil ? moves[write.path] : nil
            if write.source == nil, movedTo == nil, !confirmDeletions, CloudSyncEngine.isMassDeletion(lost + held + 1) {
                held += 1
                results.append(.rejected(reason: CloudClient.massDeletion))
                continue
            }
            if write.source == nil, movedTo == nil { lost += 1 }
            seq += 1
            rows[write.path] = Row(source: write.source, version: current + 1, seq: seq, movedTo: movedTo)
            results.append(.ok(version: current + 1))
        }
        return CloudPushResult(results: results, paused: held > 0 ? .init(deleted: held, tracked: live.count) : nil)
    }
}

/// Moving or renaming a folder never pauses Kore Cloud (Worker 0.8.7, Kore
/// PR 1003); deleting the same notes still does.
final class MoveSyncTests: XCTestCase {
    private var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("moves-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp.appendingPathComponent("vault"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temp)
    }

    private var vault: Vault { Vault(root: temp.appendingPathComponent("vault", isDirectory: true)) }

    private func engine(_ cloud: MoveCloud) -> CloudSyncEngine {
        CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: temp.appendingPathComponent("state", isDirectory: true)))
    }

    private func write(_ path: String, _ text: String) throws {
        let url = vault.url(for: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func files(prefix: String) -> [String] {
        vault.markdownPaths().map(\.path).filter { $0.hasPrefix(prefix) }.sorted()
    }

    private func seedFolder(_ cloud: MoveCloud, count: Int = 300) async throws {
        for i in 0..<count { try write("Old/Note \(i).md", "# Note \(i)\n") }
        try write("Keep.md", "# Keep\n")
        let first = try await engine(cloud).sync()
        XCTAssertNil(first)
        let live = await cloud.live.count
        XCTAssertEqual(live, count + 1)
    }

    func testPairingTakesEachCreationOnce() {
        let moves = CloudMoves.pair(
            deleted: ["A/x.md", "B/x.md", "A/y.md", "A/z.md"],
            created: ["C/x.md", "C/y.md"]
        )
        XCTAssertEqual(moves, ["A/x.md": "C/x.md", "A/y.md": "C/y.md"])
    }

    func testBatchesKeepEachMoveInOnePush() {
        let moves = ["Old/a.md": "New/a.md", "Old/b.md": "New/b.md"]
        let writes = ["New/a.md", "Gone.md", "New/b.md", "Old/a.md", "Old/b.md", "Edit.md"]
        let batches = CloudMoves.batches(writes, size: 3, path: { $0 }, moves: moves)
        XCTAssertEqual(batches.flatMap { $0 }.sorted(), writes.sorted())
        XCTAssertTrue(batches.allSatisfy { $0.count <= 3 })
        for (from, to) in moves {
            XCTAssertTrue(batches.contains { $0.contains(from) && $0.contains(to) }, "\(from) goes with \(to)")
        }
    }

    /// The folder moved on this iPhone: 300 deletions and 300 creations of
    /// the same names go up in pairs, and nothing pauses.
    func testMovingAFolderOf300NotesNeverPauses() async throws {
        let cloud = MoveCloud()
        try await seedFolder(cloud)
        try FileManager.default.moveItem(at: vault.url(for: "Old"), to: vault.url(for: "New"))

        let result = try await engine(cloud).sync()
        XCTAssertNil(result)
        let live = await cloud.live
        XCTAssertEqual(live.filter { $0.hasPrefix("New/") }.count, 300)
        XCTAssertTrue(live.filter { $0.hasPrefix("Old/") }.isEmpty)
        let lost = await cloud.lost
        XCTAssertEqual(lost, 0, "Kore Cloud counted no deletion")
        let pushes = await cloud.pushes
        for push in pushes {
            let created = Set(push.filter { $0.source != nil }.map { ($0.path as NSString).lastPathComponent })
            for deletion in push where deletion.source == nil {
                XCTAssertTrue(created.contains((deletion.path as NSString).lastPathComponent), "\(deletion.path) went with its creation")
            }
        }
    }

    /// The same 300 notes deleted instead: the hold keeps them here.
    func testDeleting300NotesStillPauses() async throws {
        let cloud = MoveCloud()
        try await seedFolder(cloud)
        try FileManager.default.removeItem(at: vault.url(for: "Old"))

        let result = try await engine(cloud).sync()
        guard case .outgoing(let deleted, _, _) = result else { return XCTFail("expected an outgoing pause, got \(String(describing: result))") }
        XCTAssertEqual(deleted, 300)
        let live = await cloud.live.count
        XCTAssertEqual(live, 301, "nothing left Kore Cloud")
    }

    /// Moved on another device: the removals carry `movedTo`, so the pull
    /// applies them without asking, and the notes end up in the new folder.
    func testAFolderMovedElsewhereArrivesWithoutAPause() async throws {
        let cloud = MoveCloud()
        try await seedFolder(cloud)
        for i in 0..<300 {
            await cloud.put("New/Note \(i).md", "# Note \(i)\n")
            await cloud.put("Old/Note \(i).md", nil, movedTo: "New/Note \(i).md")
        }

        let result = try await engine(cloud).sync()
        XCTAssertNil(result)
        XCTAssertEqual(files(prefix: "New/").count, 300)
        XCTAssertTrue(files(prefix: "Old/").isEmpty)
    }

    /// The caller hears where a note moved to, so a page open on it follows;
    /// a deletion says nothing more than that the note went.
    func testAPullTellsAMoveFromADeletion() async throws {
        let cloud = MoveCloud()
        try await seedFolder(cloud, count: 2)
        await cloud.put("New/Note 0.md", "# Note 0\n")
        await cloud.put("Old/Note 0.md", nil, movedTo: "New/Note 0.md")
        await cloud.put("Old/Note 1.md", nil)

        let engine = engine(cloud)
        _ = try await engine.sync()
        let disk = await engine.takeDiskChanges()
        XCTAssertEqual(disk.removed.sorted { $0.path < $1.path }, [
            Departure(path: "Old/Note 0.md", movedTo: "New/Note 0.md"), Departure(path: "Old/Note 1.md"),
        ])
        let next = await engine.takeDiskChanges()
        XCTAssertTrue(next.removed.isEmpty, "told once")
    }

    /// Moved twice before this device heard of it: the folder in between was
    /// never here, and the page still finds its note.
    func testAPullFollowsANoteThatMovedTwice() async throws {
        let cloud = MoveCloud()
        try await seedFolder(cloud, count: 1)
        await cloud.put("New/Note 0.md", nil, movedTo: "Last/Note 0.md")
        await cloud.put("Last/Note 0.md", "# Note 0\n")
        await cloud.put("Old/Note 0.md", nil, movedTo: "New/Note 0.md")

        let engine = engine(cloud)
        _ = try await engine.sync()
        let disk = await engine.takeDiskChanges()
        XCTAssertEqual(disk.removed, [Departure(path: "Old/Note 0.md", movedTo: "Last/Note 0.md")])
    }

    /// The same removals without `movedTo` are a wipe: the pull pauses.
    func testAnIncomingWipeOf300StillPauses() async throws {
        let cloud = MoveCloud()
        try await seedFolder(cloud)
        for i in 0..<300 { await cloud.put("Old/Note \(i).md", nil) }

        let result = try await engine(cloud).sync()
        guard case .incoming = result else { return XCTFail("expected an incoming pause, got \(String(describing: result))") }
        XCTAssertEqual(files(prefix: "Old/").count, 300)
    }

    /// In the background a move goes whole; a plain deletion still waits.
    func testABackgroundRunSendsMovesButKeepsDeletions() async throws {
        let cloud = MoveCloud()
        try await seedFolder(cloud, count: 5)
        try FileManager.default.moveItem(at: vault.url(for: "Old"), to: vault.url(for: "New"))
        try FileManager.default.removeItem(at: vault.url(for: "Keep.md"))

        _ = try await engine(cloud).sync(background: true)
        let live = await cloud.live
        XCTAssertEqual(live.filter { $0.hasPrefix("New/") }.count, 5)
        XCTAssertTrue(live.filter { $0.hasPrefix("Old/") }.isEmpty)
        XCTAssertTrue(live.contains("Keep.md"), "a deletion waits for the app")
    }
}

/// A Mac takes "Growth trick.md" and "Growth Trick.md" for one
/// file; Kore Cloud holds two notes. The old path of a move that changes only
/// capitals is then the note itself (2026-12-23).
final class CapitalsTests: XCTestCase {
    private let old = "Books/Growth trick.md", new = "Books/Growth Trick.md"
    private var temp: URL!
    private var vault: Vault { Vault(root: temp.appendingPathComponent("vault", isDirectory: true)) }

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("capitals-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp.appendingPathComponent("vault/Books"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: temp) }

    private var listed: [String] { vault.markdownPaths().map(\.path) }

    /// The iPhone simulator looks names up with capitals told apart, but its
    /// files are on the Mac's disk, which holds one name for both. A real
    /// iPhone keeps two files; a real Mac finds one under either name.
    private func diskIsNeitherDevice() throws -> Bool {
        let folder = temp.appendingPathComponent("disk", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "a".write(to: folder.appendingPathComponent("name"), atomically: true, encoding: .utf8)
        let other = folder.appendingPathComponent("Name")
        guard !FileManager.default.fileExists(atPath: other.path) else { return false }
        try? "b".write(to: other, atomically: true, encoding: .utf8)
        return try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1
    }

    /// Another device's move, landing here on the text agreed before it.
    private func pull(_ text: String) async throws -> (CloudSyncEngine, MoveCloud) {
        let cloud = MoveCloud()
        await cloud.put(old, "one\n")
        let sync = CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: temp.appendingPathComponent("state", isDirectory: true)))
        _ = try await sync.sync()
        #if os(Linux)
        // A disk that tells capitals apart: a link makes both names one file.
        try FileManager.default.createSymbolicLink(atPath: vault.url(for: new).path, withDestinationPath: "Growth trick.md")
        #endif
        await cloud.put(new, text)
        await cloud.put(old, nil, movedTo: new)
        _ = try await sync.sync()
        return (sync, cloud)
    }

    func testAMoveOfCapitalsKeepsTheFileUnderItsNewName() async throws {
        try XCTSkipIf(diskIsNeitherDevice(), "the simulator's disk is neither an iPhone's nor a Mac's")
        let (sync, cloud) = try await pull("one\n")
        let disk = await sync.takeDiskChanges()
        XCTAssertEqual(disk.removed, [Departure(path: old, movedTo: new)], "a page open on it follows")
        _ = try await sync.sync()
        XCTAssertEqual(listed, [new])
        XCTAssertEqual(try String(contentsOf: vault.url(for: new), encoding: .utf8), "one\n")
        let rows = await cloud.live
        XCTAssertEqual(rows, [new])
    }

    func testANoteOfItsOwnIsStillDeleted() async throws {
        let cloud = MoveCloud()
        await cloud.put(old, "one\n")
        await cloud.put("Books/Other.md", "two\n")
        let sync = CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: temp.appendingPathComponent("state", isDirectory: true)))
        _ = try await sync.sync()
        await cloud.put(old, nil)
        _ = try await sync.sync()
        XCTAssertEqual(listed, ["Books/Other.md"])
    }
}
