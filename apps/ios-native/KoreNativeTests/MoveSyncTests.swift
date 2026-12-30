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

    /// Words written here and not sent yet (no network) as another device
    /// moves the note: they go to its new place, and no copy stays at the old.
    func testWordsNotSentYetFollowAMove() async throws {
        let cloud = MoveCloud()
        try write("Old/Note.md", "one\ntwo\nthree\n")
        _ = try await engine(cloud).sync()
        try write("Old/Note.md", "one\ntwo\nthree mine\n")
        // Kore Cloud tells the two halves of a move in either order.
        await cloud.put("Old/Note.md", nil, movedTo: "New/Note.md")
        await cloud.put("New/Note.md", "one theirs\ntwo\nthree\n")

        let engine = engine(cloud)
        _ = try await engine.sync()
        XCTAssertEqual(files(prefix: ""), ["New/Note.md"])
        XCTAssertEqual(try vault.read("New/Note.md"), "one theirs\ntwo\nthree mine\n")
        let rows = await cloud.rows
        XCTAssertEqual(rows["New/Note.md"]?.source, "one theirs\ntwo\nthree mine\n", "every device gets them")
        XCTAssertNil(rows["Old/Note.md"]?.source)
        let disk = await engine.takeDiskChanges()
        XCTAssertEqual(disk.removed, [Departure(path: "Old/Note.md", movedTo: "New/Note.md")])
        XCTAssertEqual(disk.changed, ["New/Note.md"])
    }

    /// The same line written two ways: both stay.
    func testWordsThatClashWithAMovedNoteStayBesideThem() async throws {
        let cloud = MoveCloud()
        try write("Old/Note.md", "one\ntwo\n")
        _ = try await engine(cloud).sync()
        try write("Old/Note.md", "one mine\ntwo\n")
        await cloud.put("New/Note.md", "one theirs\ntwo\n")
        await cloud.put("Old/Note.md", nil, movedTo: "New/Note.md")
        _ = try await engine(cloud).sync()
        XCTAssertEqual(files(prefix: ""), ["New/Note.md"])
        let text = try vault.read("New/Note.md")
        XCTAssertTrue(text.contains("one mine") && text.contains("one theirs"), text)
    }

    /// Typed and sent before this device heard of the move: the push finds
    /// the note gone, and the words go to its new place all the same.
    func testWordsSentAsTheNoteMovesFollowIt() async throws {
        let cloud = MoveCloud()
        try write("Old/Note.md", "one\ntwo\n")
        let engine = engine(cloud)
        _ = try await engine.sync()
        await cloud.put("New/Note.md", "one\ntwo\n")
        await cloud.put("Old/Note.md", nil, movedTo: "New/Note.md")
        try write("Old/Note.md", "one\ntwo mine\n")
        await engine.localChanged(["Old/Note.md"])

        _ = try await engine.flush()
        XCTAssertEqual(files(prefix: ""), ["New/Note.md"])
        XCTAssertEqual(try vault.read("New/Note.md"), "one\ntwo mine\n")
        let live = await cloud.live
        XCTAssertEqual(live, ["New/Note.md"], "no copy on any device")
        let disk = await engine.takeDiskChanges()
        XCTAssertEqual(disk.removed, [Departure(path: "Old/Note.md", movedTo: "New/Note.md")])
    }

    /// Deleted there as it was typed in here: the words bring it back, at once.
    func testWordsSentAsTheNoteIsDeletedBringItBack() async throws {
        let cloud = MoveCloud()
        try write("Old/Note.md", "one\n")
        let engine = engine(cloud)
        _ = try await engine.sync()
        await cloud.put("Old/Note.md", nil)
        try write("Old/Note.md", "one mine\n")
        await engine.localChanged(["Old/Note.md"])
        _ = try await engine.flush()
        let rows = await cloud.rows
        XCTAssertEqual(rows["Old/Note.md"]?.source, "one mine\n")
        XCTAssertEqual(try vault.read("Old/Note.md"), "one mine\n")
    }

    /// Another note of the same name, not the one that was here: the words stay.
    func testWordsNeverJoinAnotherNoteOfTheSameName() async throws {
        let cloud = MoveCloud()
        try write("Work/Plan.md", "# Plan\nwork\n")
        _ = try await engine(cloud).sync()
        try write("Work/Plan.md", "# Plan\nwork\nmine\n")
        await cloud.put("Home/Plan.md", "# Plan\nhome\n")
        await cloud.put("Work/Plan.md", nil, movedTo: "Home/Plan.md")
        _ = try await engine(cloud).sync()
        XCTAssertEqual(try vault.read("Home/Plan.md"), "# Plan\nhome\n")
        XCTAssertEqual(try vault.read("Work/Plan.md"), "# Plan\nwork\nmine\n")
    }

    /// The new place never arrived here: the words stay where they are.
    func testWordsStayWhenTheMovedNoteIsNotHere() async throws {
        let cloud = MoveCloud()
        try write("Old/Note.md", "one\n")
        _ = try await engine(cloud).sync()
        try write("Old/Note.md", "one mine\n")
        await cloud.put("Old/Note.md", nil, movedTo: "New/Note.md")
        _ = try await engine(cloud).sync()
        XCTAssertEqual(try vault.read("Old/Note.md"), "one mine\n")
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

    /// Another device's move, landing here on the text agreed before it.
    private func pull(_ text: String) async throws -> (CloudSyncEngine, MoveCloud) {
        let cloud = MoveCloud()
        await cloud.put(old, "one\n")
        let sync = CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: temp.appendingPathComponent("state", isDirectory: true)))
        _ = try await sync.sync()
        #if os(Linux)
        // A disk that tells capitals apart: a link makes both names one file.
        if try CapitalsOnDisk.of(temp) == .twoFiles { try FileManager.default.createSymbolicLink(atPath: vault.url(for: new).path, withDestinationPath: "Growth trick.md") }
        #endif
        await cloud.put(new, text)
        await cloud.put(old, nil, movedTo: new)
        _ = try await sync.sync()
        return (sync, cloud)
    }

    func testAMoveOfCapitalsKeepsTheFileUnderItsNewName() async throws {
        try XCTSkipIf(CapitalsOnDisk.of(temp) == .neither, "the simulator's disk is neither an iPhone's nor a Mac's")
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

    /// Renamed here, only its capitals: Kore Cloud keeps one note, not both names.
    func testARenameOfCapitalsHereLeavesOneNote() async throws {
        try XCTSkipUnless(CapitalsOnDisk.of(temp) == .oneFile, "only a Mac's disk takes both names for one file")
        let cloud = MoveCloud()
        let sync = CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: temp.appendingPathComponent("state", isDirectory: true)))
        try vault.append("one", to: old)
        _ = try await sync.sync()
        XCTAssertTrue(renameOnDisk(vault.url(for: old), vault.url(for: new)))
        await sync.localChanged([old])
        _ = try await sync.flush()
        await sync.localChanged([new])
        _ = try await sync.flush()
        let rows = await cloud.live
        XCTAssertEqual(rows, [new])
        _ = try await sync.sync()
        XCTAssertEqual(listed, [new])
    }

    /// Two notes in Kore Cloud whose names differ only by capitals: the second
    /// takes another name everywhere, and each keeps its own text.
    func testTheSecondNoteOfOneNameTakesAnother() async throws {
        try XCTSkipUnless(CapitalsOnDisk.of(temp) == .oneFile, "only a Mac's disk takes both names for one file")
        let cloud = MoveCloud()
        await cloud.put(old, "one\n")
        await cloud.put(new, "two\n")
        let sync = CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: temp.appendingPathComponent("state", isDirectory: true)))
        for _ in 0..<3 { _ = try await sync.sync() }
        let other = "Books/Growth Trick 2.md"
        let notes = await cloud.rows.compactMapValues(\.source)
        XCTAssertEqual(notes, [old: "one\n", other: "two\n"])
        XCTAssertEqual(Set(listed), [old, other])
        XCTAssertEqual(try vault.read(old), "one\n")
        XCTAssertEqual(try vault.read(other), "two\n")
    }

    /// A note of this Mac's, not yet in Kore Cloud, and a new one elsewhere: both stay whole.
    func testANoteBornHereKeepsItsNameAndItsText() async throws {
        try XCTSkipUnless(CapitalsOnDisk.of(temp) == .oneFile, "only a Mac's disk takes both names for one file")
        let cloud = MoveCloud()
        let sync = CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: temp.appendingPathComponent("state", isDirectory: true)))
        await cloud.put("Other.md", "other\n")
        _ = try await sync.sync()
        try "---\nprivate: true\n---\nmine\n".write(to: vault.url(for: old), atomically: true, encoding: .utf8)
        await cloud.put(new, "two\n")
        for _ in 0..<2 { _ = try await sync.sync() }
        let notes = await cloud.rows.compactMapValues(\.source)
        XCTAssertEqual(notes, ["Other.md": "other\n", "Books/Growth Trick 2.md": "two\n"])
        XCTAssertEqual(try vault.read(old), "---\nprivate: true\n---\nmine\n")
    }

    /// Two notes an earlier version already keeps as one: left alone while they
    /// say the same, and told apart once one of them is written elsewhere.
    func testAPairThatSaysTheSameStaysUntilOneChanges() async throws {
        try XCTSkipUnless(CapitalsOnDisk.of(temp) == .oneFile, "only a Mac's disk takes both names for one file")
        let cloud = MoveCloud()
        await cloud.put(old, "one\n")
        await cloud.put(new, "one\n")
        let sync = CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: temp.appendingPathComponent("state", isDirectory: true)))
        for _ in 0..<2 { _ = try await sync.sync() }
        let before = await cloud.live
        XCTAssertEqual(Set(before), [old, new])
        await cloud.put(new, "one\nmore\n")
        for _ in 0..<2 { _ = try await sync.sync() }
        let notes = await cloud.rows.compactMapValues(\.source)
        XCTAssertEqual(notes, [old: "one\n", "Books/Growth Trick 2.md": "one\nmore\n"])
    }

    /// A folder renamed elsewhere, only its capitals: the notes stay one each.
    func testAFolderThatChangesCapitalsTakesThemHere() async throws {
        try XCTSkipUnless(CapitalsOnDisk.of(temp) == .oneFile, "only a Mac's disk takes both names for one file")
        let cloud = MoveCloud()
        let sync = CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: temp.appendingPathComponent("state", isDirectory: true)))
        for note in ["One.md", "Two.md"] { try vault.append(note, to: "Books/" + note) }
        _ = try await sync.sync()
        for note in ["One.md", "Two.md"] {
            await cloud.put("books/" + note, note + "\n")
            await cloud.put("Books/" + note, nil, movedTo: "books/" + note)
        }
        _ = try await sync.sync()
        _ = try await sync.sync()
        let rows = await cloud.live
        XCTAssertEqual(rows, ["books/One.md", "books/Two.md"])
        XCTAssertEqual(listed.sorted(), rows)
    }

    /// Kore Cloud deletes a note this device never had, under a name whose
    /// file is another note: that one stays, and no second copy goes up.
    func testADeletionUnderOtherCapitalsBringsNoSecondNote() async throws {
        try XCTSkipUnless(CapitalsOnDisk.of(temp) == .oneFile, "only a Mac's disk takes both names for one file")
        let cloud = MoveCloud()
        let sync = CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: temp.appendingPathComponent("state", isDirectory: true)))
        try vault.append("one", to: old)
        _ = try await sync.sync()
        try vault.append("two", to: old)
        await cloud.put(new, "one\n")
        await cloud.put(new, nil)
        _ = try await sync.sync()
        let rows = await cloud.live
        XCTAssertEqual(rows, [old])
        XCTAssertEqual(listed, [old])
    }
}

/// Kore Cloud is told which agent on this device made a write, and only
/// then: a note the owner wrote in since is theirs.
final class AgentPushTests: XCTestCase {
    private var root: URL!
    private var vault: Vault { Vault(root: root) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "agent-push-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: ".kore"), withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func put(_ path: String, _ text: String, at ms: Int64) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(ms) / 1000)], ofItemAtPath: url.path)
    }

    private func journal(_ path: String, at ms: Int64) throws {
        let url = root.appending(path: ".kore/agent-writes.jsonl")
        let line = #"{"at":\#(ms),"agent":"Codex","email":"codex@agents.kore","path":"\#(path)","why":"Prepared the review"}"# + "\n"
        try (((try? String(contentsOf: url, encoding: .utf8)) ?? "") + line).write(to: url, atomically: true, encoding: .utf8)
    }

    func testAPushNamesTheAgentAndNotTheOwnerAlsoOnceTheBackupReadTheJournal() async throws {
        let cloud = MoveCloud()
        let engine = CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: root.appending(path: ".kore/state")))
        try put("Theirs.md", "agent\n", at: 1_000)
        try put("Both.md", "agent\nmine\n", at: 9_000)
        try put("Mine.md", "mine\n", at: 1_000)
        try journal("Theirs.md", at: 1_005)
        try journal("Both.md", at: 1_006)
        try AgentJournal.clear(1, in: root)
        _ = try await engine.sync()
        let sent = await cloud.pushes.joined()
        XCTAssertEqual(Dictionary(sent.map { ($0.path, $0.author) }) { $1 }, ["Theirs.md": "Codex", "Both.md": nil, "Mine.md": nil])
        XCTAssertEqual(sent.first { $0.path == "Theirs.md" }?.why, "Prepared the review")

        // The agent moves it: both halves are its own.
        try put("Work/Theirs.md", "agent\n", at: 1_000)
        try FileManager.default.removeItem(at: root.appending(path: "Theirs.md"))
        try journal("Work/Theirs.md", at: 2_000)
        _ = try await engine.sync()
        let moved = await cloud.pushes.last ?? []
        XCTAssertEqual(Set(moved.map(\.path)), ["Theirs.md", "Work/Theirs.md"])
        XCTAssertEqual(moved.map(\.author), ["Codex", "Codex"])

        // Over another note: the deletion that makes room is the agent's too.
        try FileManager.default.removeItem(at: root.appending(path: "Work/Theirs.md"))
        try put("Mine.md", "agent\n", at: 2_500)
        try journal("Mine.md", at: 3_000)
        let before = await cloud.pushes.count
        _ = try await engine.sync()
        let over = await cloud.pushes.dropFirst(before).joined()
        XCTAssertEqual(over.filter { $0.path == "Mine.md" }.map(\.source), [nil, "agent\n"])
        XCTAssertEqual(Set(over.map(\.author)), ["Codex"])
    }
}
