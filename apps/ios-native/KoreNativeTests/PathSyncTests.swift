import XCTest
@testable import Kore_Native

/// A Kore Cloud in memory that takes notes and files alike: one text per
/// path, compare-and-swap writes, and every push written down as it came.
actor PathCloud: CloudNotesAPI, CloudFileAPI {
    private struct Row { var text: String?; var version: Int; var seq: Int; var movedTo: String? }

    enum Fault {
        /// The call never arrives.
        case lost
        /// It is done, and the answer never comes back.
        case answerLost
    }

    private var rows: [String: Row] = [:]
    private var blobs: [String: Data] = [:]
    /// The texts Kore Cloud keeps of each path once they are replaced or deleted.
    private var kept: [String: [String]] = [:]
    private var seq = 0
    private var pushes: [String] = []
    /// The place in the feed each page was asked from.
    private(set) var asked: [Int] = []
    private var pushFault: Fault?
    private var pagesUntilLost: Int?
    private var pageSize = Int.max
    private var isOff = false
    private var duringPush: (@Sendable () -> Void)?

    func loseNextPush(_ fault: Fault) { pushFault = fault }
    func losePage(after pages: Int) { pagesUntilLost = pages }
    func setPageSize(_ size: Int) { pageSize = size }
    func setOff() { isOff = true }
    func duringNextPush(_ happens: @escaping @Sendable () -> Void) { duringPush = happens }

    /// What came in since the last call: a line for each push.
    func takePushes() -> [String] {
        defer { pushes = [] }
        return pushes
    }

    /// Another device's write; nil deletes.
    func put(_ path: String, _ text: String?, movedTo: String? = nil) {
        seq += 1
        if let text { blobs[CloudFileRules.hash(Data(text.utf8))] = Data(text.utf8) }
        if let old = rows[path]?.text { kept[path, default: []].append(old) }
        rows[path] = Row(text: text, version: (rows[path]?.version ?? 0) + 1, seq: seq, movedTo: movedTo)
    }

    /// Every text that can still be read there, by path, the one it holds now last.
    var readable: [String: [String]] { kept.merging(live.mapValues { [$0] }) { $0 + $1 } }

    var live: [String: String] { rows.compactMapValues(\.text) }
    func version(_ path: String) -> Int { rows[path]?.version ?? 0 }

    private func page(since: Int, limit: Int) throws -> (rows: [(path: String, row: Row)], cursor: Int, more: Bool) {
        asked.append(since)
        if let left = pagesUntilLost {
            pagesUntilLost = left == 0 ? nil : left - 1
            if left == 0 { throw URLError(.networkConnectionLost) }
        }
        let all = rows.filter { $0.value.seq > since }.sorted { $0.value.seq < $1.value.seq }
        let page = all.prefix(min(limit, pageSize))
        return (page.map { ($0.key, $0.value) }, page.last?.value.seq ?? since, page.count < all.count)
    }

    func changes(since: Int, limit: Int) async throws -> CloudChangePage {
        let page = try page(since: since, limit: limit)
        return CloudChangePage(changes: page.rows.map {
            CloudChange(path: $0.path, source: $0.row.text, version: $0.row.version, seq: $0.row.seq, author: nil, movedTo: $0.row.movedTo)
        }, cursor: page.cursor, more: page.more)
    }

    func fileChanges(since: Int, limit: Int) async throws -> CloudFileChangePage? {
        if isOff { return nil }
        let page = try page(since: since, limit: limit)
        return CloudFileChangePage(changes: page.rows.map {
            CloudFileChange(path: $0.path, hash: $0.row.text.map { CloudFileRules.hash(Data($0.utf8)) }, size: $0.row.text?.utf8.count ?? 0,
                            version: $0.row.version, movedTo: $0.row.movedTo)
        }, cursor: page.cursor, more: page.more)
    }

    private struct Write { let path: String; let text: String?; let baseVersion: Int; var purge = false }

    /// Each write's new version, or the one it lost against.
    private func take(_ writes: [Write], confirmed: Bool) throws -> [(won: Bool, row: Row)] {
        duringPush?()
        duringPush = nil
        let fault = pushFault
        pushFault = nil
        if case .lost = fault { throw URLError(.networkConnectionLost) }
        pushes.append(writes.map { "\($0.path)@\($0.baseVersion) " + ($0.text ?? ($0.purge ? "(purged)" : "(deleted)")) }.joined(separator: ", ") + (confirmed ? ", confirmed" : ""))
        let moves = CloudMoves.pair(deleted: writes.filter { $0.text == nil }.map(\.path), created: writes.filter { $0.text != nil && $0.baseVersion == 0 }.map(\.path))
        let results = writes.map { write -> (Bool, Row) in
            let row = rows[write.path] ?? Row(version: 0, seq: 0)
            guard row.version == write.baseVersion || (row.text == nil && write.baseVersion == 0) else { return (false, row) }
            put(write.path, write.text, movedTo: write.text == nil ? moves[write.path] : nil)
            if write.purge { // what the note was called before goes too (apps/cloud/src/purge.ts)
                for path in [write.path] + rows.filter({ $0.value.movedTo == write.path }).keys { kept[path] = nil }
            }
            return (true, rows[write.path] ?? row)
        }
        if fault != nil { throw URLError(.networkConnectionLost) }
        return results
    }

    func push(_ writes: [CloudWrite], confirmDeletions: Bool) async throws -> CloudPushResult {
        let results = try take(writes.map { Write(path: $0.path, text: $0.source, baseVersion: $0.baseVersion, purge: $0.purge) }, confirmed: confirmDeletions)
        return CloudPushResult(results: results.map { $0.won ? .ok(version: $0.row.version) : .conflict(version: $0.row.version, source: $0.row.text) }, paused: nil)
    }

    func pushFiles(_ writes: [CloudFileWrite], confirmDeletions: Bool) async throws -> CloudFilePushResult {
        let results = try take(writes.map { write in
            Write(path: write.path, text: write.hash.flatMap { blobs[$0] }.map { String(decoding: $0, as: UTF8.self) }, baseVersion: write.baseVersion)
        }, confirmed: confirmDeletions)
        return CloudFilePushResult(results: results.map { won, row in
            won ? .ok(version: row.version) : .conflict(version: row.version, hash: row.text.map { CloudFileRules.hash(Data($0.utf8)) }, size: row.text?.utf8.count ?? 0)
        }, paused: nil)
    }

    func uploadBlob(_ hash: String, _ bytes: Data) async throws { blobs[hash] = bytes }

    func downloadBlob(_ hash: String) async throws -> Data {
        guard let bytes = blobs[hash] else { throw CloudError.http(404, "") }
        return bytes
    }
}

/// What the two syncs hold.
enum SyncKind: CaseIterable {
    case notes, files

    func path(_ name: String) -> String { name + (self == .notes ? ".md" : ".txt") }
    /// The record's file, the key its paths are under, and its two small companions.
    var record: String { self == .notes ? "index.json" : "files.json" }
    var entries: String { self == .notes ? "notes" : "files" }
    var hold: String { self == .notes ? "holding-deletions" : "files-holding-deletions" }
    var pause: String { self == .notes ? "last-pause.json" : "files.pause.json" }
}

/// One device that syncs one kind of path, and what it leaves on disk.
final class SyncDevice {
    typealias Paused = CloudSyncEngine.Paused

    let kind: SyncKind
    let vault: Vault
    let records: URL
    let cloud = PathCloud()
    private var notes: CloudSyncEngine?
    private var files: CloudFileSyncEngine?

    init(_ kind: SyncKind, in temp: URL) throws {
        self.kind = kind
        let folder = temp.appendingPathComponent("\(kind)-\(UUID().uuidString)", isDirectory: true)
        vault = Vault(root: folder.appendingPathComponent("vault", isDirectory: true))
        records = folder.appendingPathComponent("records", isDirectory: true)
        for url in [vault.root, records] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        relaunch()
    }

    /// The app closed and opened again: only what is on disk is left.
    func relaunch() {
        switch kind {
        case .notes: notes = CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: records))
        case .files: files = CloudFileSyncEngine(cloud: cloud, vault: vault, state: CloudFileState(file: records.appendingPathComponent(kind.record)))
        }
    }

    @discardableResult
    func sync(yes: Bool = false, shown: Set<String>? = nil, scan: Bool = true) async throws -> Paused? {
        if let notes, kind == .notes { return try await notes.sync(confirmDeletions: yes, shown: shown, scan: scan) }
        return try await files?.sync(confirmDeletions: yes, shown: shown, scan: scan)
    }

    /// Sends the edits of `names`, and nothing else.
    @discardableResult
    func flush(_ names: String...) async throws -> Paused? {
        let paths = names.map(kind.path)
        if let notes, kind == .notes { await notes.localChanged(paths); return try await notes.flush() }
        await files?.localChanged(paths)
        return try await files?.flush()
    }

    func write(_ name: String, _ text: String) throws {
        let url = vault.url(for: kind.path(name))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func remove(_ name: String) throws { try FileManager.default.removeItem(at: vault.url(for: kind.path(name))) }

    func move(_ name: String, to other: String) throws {
        let target = vault.url(for: kind.path(other))
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: vault.url(for: kind.path(name)), to: target)
    }

    /// Every file of the vault, the trash too, by its path without the ending.
    var disk: [String: String] {
        let root = vault.root.standardizedFileURL.path
        guard let walker = FileManager.default.enumerator(at: vault.root, includingPropertiesForKeys: [.isRegularFileKey]) else { return [:] }
        var found: [String: String] = [:]
        for case let url as URL in walker where (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            let path = String(url.standardizedFileURL.path.dropFirst(root.count + 1))
            found[path.replacingOccurrences(of: kind.path(""), with: "")] = (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) }
        }
        return found
    }

    /// The record as it is saved.
    var record: [String: Any] {
        (try? Data(contentsOf: records.appendingPathComponent(kind.record))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    /// The version saved for each path, by its name without the ending.
    var versions: [String: Int] {
        let entries = record[kind.entries] as? [String: [String: Any]] ?? [:]
        return Dictionary(uniqueKeysWithValues: entries.map { ($0.key.replacingOccurrences(of: kind.path(""), with: ""), $0.value["version"] as? Int ?? -1) })
    }

    var cursor: Int? { record["cursor"] as? Int }
    func has(_ record: String) -> Bool { FileManager.default.fileExists(atPath: records.appendingPathComponent(record).path) }

    func put(_ name: String, _ text: String?, movedTo: String? = nil) async { await cloud.put(kind.path(name), text, movedTo: movedTo.map(kind.path)) }

    /// The pushes since the last ask, their paths without the ending.
    func pushes() async -> [String] { await cloud.takePushes().map { $0.replacingOccurrences(of: kind.path("") + "@", with: "@") } }

    var live: [String: String] {
        get async { Dictionary(uniqueKeysWithValues: await cloud.live.map { ($0.key.replacingOccurrences(of: kind.path(""), with: ""), $0.value) }) }
    }
}

/// The rules notes and files share, played on both: what goes to Kore Cloud,
/// what is left on disk, and what the record says afterwards. Where the two
/// answer differently, the test says so.
final class PathSyncTests: XCTestCase {
    private var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("path-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: temp) }

    /// Plays `scene` for notes, then for files.
    private func onBoth(_ scene: (SyncDevice) async throws -> Void) async throws {
        for kind in SyncKind.allCases { try await scene(SyncDevice(kind, in: temp)) }
    }

    /// A device and a Kore Cloud that agree on `texts`.
    private func agree(_ device: SyncDevice, on texts: [String: String]) async throws {
        for (name, text) in texts.sorted(by: { $0.key < $1.key }) { try device.write(name, text) }
        try await device.sync()
        _ = await device.pushes()
    }

    private func check(_ device: SyncDevice, pushed: [String], disk: [String: String], versions: [String: Int], _ line: UInt = #line) async {
        let pushes = await device.pushes()
        XCTAssertEqual(pushes, pushed, "\(device.kind)", line: line)
        XCTAssertEqual(device.disk, disk, "\(device.kind)", line: line)
        XCTAssertEqual(device.versions, versions, "\(device.kind)", line: line)
    }

    /// Nothing left to say: another full sync, after a relaunch, sends nothing.
    private func assertSettled(_ device: SyncDevice, _ line: UInt = #line) async throws {
        let (disk, versions) = (device.disk, device.versions)
        device.relaunch()
        let paused = try await device.sync()
        XCTAssertNil(paused, line: line)
        await check(device, pushed: [], disk: disk, versions: versions, line)
        let live = await device.live
        XCTAssertEqual(live, disk.filter { !$0.key.hasPrefix(".trash/") }, "\(device.kind)", line: line)
    }

    // MARK: One side changes

    func testACreationGoesUpAndComesDown() async throws {
        try await onBoth { device in
            try device.write("mine", "one\n")
            await device.put("Sub/theirs", "two\n")
            try await device.sync()
            await check(device, pushed: ["mine@0 one\n"], disk: ["mine": "one\n", "Sub/theirs": "two\n"], versions: ["mine": 1, "Sub/theirs": 1])
            XCTAssertEqual(device.cursor, 1, "its own write is read back by the next pull")
            try await assertSettled(device)
            XCTAssertEqual(device.cursor, 2)
        }
    }

    func testAnEditGoesUpAndComesDown() async throws {
        try await onBoth { device in
            try await agree(device, on: ["a": "a1\n", "b": "b1\n"])
            try device.write("a", "a2\n")
            await device.put("b", "b2\n")
            try await device.sync()
            // A file replaced here goes to the trash first; a note's old text is agreed on, and Kore Cloud keeps it.
            let trashed = device.kind == .files ? [".trash/b": "b1\n"] : [:]
            await check(device, pushed: ["a@1 a2\n"], disk: ["a": "a2\n", "b": "b2\n"].merging(trashed) { $1 }, versions: ["a": 2, "b": 2])
            try await assertSettled(device)
        }
    }

    func testADeletionGoesUpAndComesDownToTheTrash() async throws {
        try await onBoth { device in
            try await agree(device, on: ["a": "a1\n", "b": "b1\n", "c": "c1\n"])
            try device.remove("a")
            await device.put("b", nil)
            try await device.sync()
            await check(device, pushed: ["a@1 (deleted)"], disk: ["c": "c1\n", ".trash/b": "b1\n"], versions: ["c": 1])
            try await assertSettled(device)
        }
    }

    func testAMoveGoesUpInOnePushAndComesDown() async throws {
        try await onBoth { device in
            try await agree(device, on: ["Old/a": "a1\n", "b": "b1\n"])
            try device.move("Old/a", to: "New/a")
            await device.put("Far/b", "b1\n")
            await device.put("b", nil, movedTo: "Far/b")
            try await device.sync()
            await check(device, pushed: ["New/a@0 a1\n, Old/a@1 (deleted)"], disk: ["New/a": "a1\n", "Far/b": "b1\n", ".trash/b": "b1\n"], versions: ["New/a": 1, "Far/b": 1])
            try await assertSettled(device)
        }
    }

    // MARK: Both sides change

    func testBothEditsStayWhenAPullBringsTheirs() async throws {
        try await onBoth { device in
            try await agree(device, on: ["a": "top\n\nmiddle\n\nend\n"])
            try device.write("a", "top, mine\n\nmiddle\n\nend\n")
            await device.put("a", "top\n\nmiddle\n\nend, theirs\n")
            try await device.sync()
            switch device.kind {
            case .notes:
                let both = "top, mine\n\nmiddle\n\nend, theirs\n"
                await check(device, pushed: ["a@2 \(both)"], disk: ["a": both], versions: ["a": 3])
            case .files:
                let (mine, theirs) = ("top, mine\n\nmiddle\n\nend\n", "top\n\nmiddle\n\nend, theirs\n")
                await check(device, pushed: ["a (conflict)@0 \(theirs), a@2 \(mine)"], disk: ["a": mine, "a (conflict)": theirs], versions: ["a": 3, "a (conflict)": 1])
            }
            try await assertSettled(device)
        }
    }

    func testBothEditsStayWhenAPushLosesTheRace() async throws {
        try await onBoth { device in
            try await agree(device, on: ["a": "top\n\nmiddle\n\nend\n"])
            try device.write("a", "top, mine\n\nmiddle\n\nend\n")
            await device.put("a", "top\n\nmiddle\n\nend, theirs\n")
            try await device.flush("a")
            let (mine, theirs) = ("top, mine\n\nmiddle\n\nend\n", "top\n\nmiddle\n\nend, theirs\n")
            switch device.kind {
            case .notes:
                let both = "top, mine\n\nmiddle\n\nend, theirs\n"
                await check(device, pushed: ["a@1 \(mine)", "a@2 \(both)"], disk: ["a": both], versions: ["a": 3])
            case .files:
                await check(device, pushed: ["a@1 \(mine)", "a@2 \(mine)"], disk: ["a": mine, "a (conflict)": theirs], versions: ["a": 3])
                try await device.flush()
                await check(device, pushed: ["a (conflict)@0 \(theirs)"], disk: ["a": mine, "a (conflict)": theirs], versions: ["a": 3, "a (conflict)": 1])
            }
            try await assertSettled(device)
        }
    }

    func testAnEditBeatsADeletion() async throws {
        try await onBoth { device in
            try await agree(device, on: ["a": "a1\n", "b": "b1\n", "c": "c1\n"])
            try device.write("a", "a2\n")
            await device.put("a", nil)
            try device.remove("b")
            await device.put("b", "b2\n")
            try await device.sync()
            // A note made again over its deletion is new to Kore Cloud's own count or not: the base says which.
            await check(device, pushed: ["a@2 a2\n"], disk: ["a": "a2\n", "b": "b2\n", "c": "c1\n"], versions: ["a": 3, "b": 2, "c": 1])
            try await assertSettled(device)
        }
    }

    func testAnEditBeatsADeletionThatAPushMeets() async throws {
        try await onBoth { device in
            try await agree(device, on: ["b": "b1\n", "c": "c1\n"])
            try device.remove("b")
            await device.put("b", "b2\n")
            try await device.flush("b")
            await check(device, pushed: ["b@1 (deleted)"], disk: ["b": "b2\n", "c": "c1\n"], versions: ["b": 2, "c": 1])
            try await assertSettled(device)
        }
    }

    func testBornOnBothSidesOnceJoinedKeepsBoth() async throws {
        try await onBoth { device in
            try await agree(device, on: ["seed": "seed\n"])
            try device.write("a", "mine\n")
            await device.put("a", "theirs\n")
            try await device.sync()
            let disk = device.disk
            XCTAssertTrue(disk.values.contains { $0.contains("mine") } && disk.values.contains { $0.contains("theirs") }, "\(disk)")
            XCTAssertNil(disk.keys.first { $0.hasPrefix(".trash/") })
            _ = await device.pushes()
            try await assertSettled(device)
        }
    }

    func testJoiningTakesKoreCloudsTextAndTrashesThisOne() async throws {
        try await onBoth { device in
            try device.write("a", "mine\n")
            try device.write("same", "same\n")
            await device.put("a", "theirs\n")
            await device.put("same", "same\n")
            await device.put("old", "old\n")
            await device.put("old", nil)
            try device.write("old", "old\n")
            try await device.sync()
            await check(device, pushed: [], disk: ["a": "theirs\n", ".trash/a": "mine\n", "same": "same\n", ".trash/old": "old\n"], versions: ["a": 1, "same": 1])
            try await assertSettled(device)
        }
    }

    // MARK: Cut short

    func testAPushThatNeverArrivesGoesAgain() async throws {
        try await onBoth { device in
            try await agree(device, on: ["a": "a1\n", "b": "b1\n"])
            try device.write("a", "a2\n")
            await device.cloud.loseNextPush(.lost)
            do { try await device.flush("a"); XCTFail("the loss is reported") } catch {}
            await check(device, pushed: [], disk: ["a": "a2\n", "b": "b1\n"], versions: ["a": 1, "b": 1])
            // Nobody names it again: it was kept.
            try await device.flush()
            await check(device, pushed: ["a@1 a2\n"], disk: ["a": "a2\n", "b": "b1\n"], versions: ["a": 2, "b": 1])
            try await assertSettled(device)
        }
    }

    func testAnAnswerThatNeverArrivesLeavesOneCopy() async throws {
        try await onBoth { device in
            try await agree(device, on: ["a": "a1\n", "b": "b1\n"])
            for (name, text) in [("a", "a2\n"), ("new", "n1\n")] {
                try device.write(name, text)
                await device.cloud.loseNextPush(.answerLost)
                do { try await device.flush(name); XCTFail("the loss is reported") } catch {}
            }
            _ = await device.pushes()
            device.relaunch()
            try await device.sync()
            await check(device, pushed: [], disk: ["a": "a2\n", "b": "b1\n", "new": "n1\n"], versions: ["a": 2, "b": 1, "new": 1])
            try await assertSettled(device)
        }
    }

    func testAPullCutShortGoesOnFromTheLastWholePage() async throws {
        try await onBoth { device in
            for name in ["a", "b", "c", "d"] { await device.put(name, "\(name)1\n") }
            await device.cloud.setPageSize(2)
            await device.cloud.losePage(after: 1)
            do { try await device.sync(); XCTFail("the loss is reported") } catch {}
            XCTAssertEqual(device.disk, ["a": "a1\n", "b": "b1\n"])
            XCTAssertEqual(device.cursor, 2)
            XCTAssertEqual(device.record["joining"] as? Bool, true)
            device.relaunch()
            try await device.sync()
            await check(device, pushed: [], disk: ["a": "a1\n", "b": "b1\n", "c": "c1\n", "d": "d1\n"], versions: ["a": 1, "b": 1, "c": 1, "d": 1])
            XCTAssertEqual(device.record["joining"] as? Bool, false)
            let asked = await device.cloud.asked
            XCTAssertEqual(asked, [0, 2, 2], "\(device.kind)")
        }
    }

    /// A pull cut short after a deletion lands none of it, and reads it again.
    func testADeletionWaitsForTheEndOfThePull() async throws {
        try await onBoth { device in
            try await agree(device, on: ["a": "a1\n", "b": "b1\n"])
            try await device.sync()
            let cursor = device.cursor
            await device.put("a", nil)
            await device.put("c", "c1\n")
            await device.put("d", "d1\n")
            await device.cloud.setPageSize(2)
            await device.cloud.losePage(after: 1)
            do { try await device.sync(scan: false); XCTFail("the loss is reported") } catch {}
            XCTAssertEqual(device.disk, ["a": "a1\n", "b": "b1\n", "c": "c1\n"])
            XCTAssertEqual(device.cursor, cursor)
            _ = await device.pushes()
            device.relaunch()
            try await device.sync()
            await check(device, pushed: [], disk: [".trash/a": "a1\n", "b": "b1\n", "c": "c1\n", "d": "d1\n"], versions: ["b": 1, "c": 1, "d": 1])
            try await assertSettled(device)
        }
    }

    /// A pull that fails holds this device's notes back, and not its files.
    func testWhatGoesUpWhenAPullFails() async throws {
        try await onBoth { device in
            try await agree(device, on: ["a": "a1\n"])
            try device.write("a", "a2\n")
            await device.cloud.losePage(after: 0)
            do { try await device.sync(); XCTFail("the loss is reported") } catch {}
            let pushes = await device.pushes()
            XCTAssertEqual(pushes, device.kind == .notes ? [] : ["a@1 a2\n"])
            try await device.sync()
            _ = await device.pushes()
            try await assertSettled(device)
        }
    }

    // MARK: Mass deletions

    private func names(_ range: Range<Int>) -> Set<String> { Set(range.map { "n\($0)" }) }

    private func agreeOnMany(_ device: SyncDevice, _ count: Int = 40) async throws {
        try await agree(device, on: Dictionary(uniqueKeysWithValues: (0..<count).map { ("n\($0)", "text \($0)\n") }))
    }

    func testTwentyDeletionsHereWaitForTheYesAndNineteenDoNot() async throws {
        try await onBoth { device in
            try await agreeOnMany(device)
            for name in names(0..<19) { try device.remove(name) }
            var paused = try await device.sync()
            XCTAssertNil(paused)
            var live = await device.live
            XCTAssertEqual(live.count, 21)
            XCTAssertFalse(device.has(device.kind.hold))
            _ = await device.pushes()

            for name in names(20..<40) { try device.remove(name) }
            try device.write("new", "new\n")
            paused = try await device.sync()
            let held = names(20..<40).map(device.kind.path).sorted()
            XCTAssertEqual(paused, .outgoing(deleted: 20, tracked: 21, paths: held))
            XCTAssertTrue(device.has(device.kind.hold) && device.has(device.kind.pause), "both outlive the app")
            var pushes = await device.pushes()
            XCTAssertEqual(pushes, ["new@0 new\n"], "an edit goes, no deletion does")

            // Even one, once some are held, and after a relaunch.
            for name in names(21..<40) { try device.write(name, "back\n") }
            device.relaunch()
            paused = try await device.sync()
            XCTAssertEqual(paused, .outgoing(deleted: 1, tracked: 22, paths: [device.kind.path("n20")]))
            live = await device.live
            XCTAssertNotNil(live["n20"])
            _ = await device.pushes()

            device.relaunch()
            paused = try await device.sync(yes: true)
            XCTAssertNil(paused)
            pushes = await device.pushes()
            XCTAssertEqual(pushes, ["n20@1 (deleted), confirmed"])
            XCTAssertFalse(device.has(device.kind.hold) || device.has(device.kind.pause))
            try await assertSettled(device)
        }
    }

    func testAYesSendsOnlyTheDeletionsShown() async throws {
        try await onBoth { device in
            try await agreeOnMany(device)
            for name in names(0..<25) { try device.remove(name) }
            try await device.sync()
            let shown = Set(names(0..<22).map(device.kind.path)), rest = names(22..<25).map(device.kind.path).sorted()
            let paused = try await device.sync(yes: true, shown: shown)
            XCTAssertEqual(paused, .outgoing(deleted: 3, tracked: 40, paths: rest))
            let pushes = await device.pushes()
            XCTAssertTrue(pushes.allSatisfy { $0.hasSuffix(", confirmed") }, "\(pushes)")
            let live = await device.live
            XCTAssertEqual(Set(live.keys), names(22..<40))
        }
    }

    func testTwentyDeletionsThereWaitForTheYes() async throws {
        try await onBoth { device in
            try await agreeOnMany(device)
            try await device.sync()
            let cursor = device.cursor
            await device.put("new", "new\n")
            for name in names(0..<20) { await device.put(name, nil) }
            try device.write("n30", "edited\n")
            await device.cloud.setPageSize(8)
            // What the feed brings before the wipe shows lands, and counts from the next pull on.
            for tracked in [40, 41] {
                let paused = try await device.sync()
                XCTAssertEqual(paused, .incoming(deleted: 20, tracked: tracked, paths: names(0..<20).map(device.kind.path).sorted()))
                XCTAssertEqual(device.disk.filter { $0.key.hasPrefix("n") && $0.key != "new" }.count, 40)
                XCTAssertEqual(device.cursor, cursor, "the wipe is read again until the yes")
                XCTAssertTrue(device.has(device.kind.pause))
                device.relaunch()
            }
            // Nothing goes up while the question stands, a flush either.
            try await device.sync()
            let asked = try await device.flush("n30")
            guard case .incoming = asked else { return XCTFail("the question stays") }
            var pushes = await device.pushes()
            XCTAssertEqual(pushes, [])

            let done = try await device.sync(yes: true)
            XCTAssertNil(done)
            pushes = await device.pushes()
            XCTAssertEqual(pushes, ["n30@1 edited\n"])
            XCTAssertEqual(device.disk.keys.filter { $0.hasPrefix(".trash/") }.count, 20)
            XCTAssertFalse(device.has(device.kind.pause))
            try await assertSettled(device)
        }
    }

    func testNineteenDeletionsThereLandAtOnce() async throws {
        try await onBoth { device in
            try await agreeOnMany(device)
            for name in names(0..<19) { await device.put(name, nil) }
            let paused = try await device.sync()
            XCTAssertNil(paused)
            XCTAssertEqual(device.disk.keys.filter { $0.hasPrefix(".trash/") }.count, 19)
            try await assertSettled(device)
        }
    }

    /// The vault's folder is gone, or not mounted: nothing of it was deleted.
    func testAVaultThatIsNotThereDeletesNothing() async throws {
        try await onBoth { device in
            try await agree(device, on: ["a": "a1\n", "b": "b1\n"])
            let away = device.records.appendingPathComponent("away")
            try FileManager.default.moveItem(at: device.vault.root, to: away)
            let paused = try await device.sync()
            XCTAssertNil(paused)
            try FileManager.default.moveItem(at: away, to: device.vault.root)
            await check(device, pushed: [], disk: ["a": "a1\n", "b": "b1\n"], versions: ["a": 1, "b": 1])
            try await assertSettled(device)
        }
    }

    // MARK: The records on people's devices

    /// Writes the record as an app left it, its texts too, beside a vault and
    /// a Kore Cloud that hold `texts`, each at its version.
    private func leave(_ record: String, on device: SyncDevice, texts: [String: String]) async throws {
        for (name, text) in texts.sorted(by: { $0.key < $1.key }) {
            try device.write(name, text)
            await device.put(name, text)
            if device.kind == .notes {
                let base = device.records.appendingPathComponent("base", isDirectory: true)
                try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
                try Data(text.utf8).write(to: base.appendingPathComponent(CloudFileRules.hash(Data(device.kind.path(name).utf8))))
            }
        }
        try Data(record.utf8).write(to: device.records.appendingPathComponent(device.kind.record))
        device.relaunch()
    }

    private func entry(_ device: SyncDevice, _ name: String, _ text: String, version: Int = 1) -> String {
        let rest = device.kind == .notes ? "" : #","hash":"\#(CloudFileRules.hash(Data(text.utf8)))","size":\#(text.utf8.count)"#
        return #""\#(device.kind.path(name))":{"version":\#(version),"modifiedMs":0\#(rest)}"#
    }

    /// Today's record, key by key, and the first ones, which had only two.
    func testASavedRecordIsReadAsItWas() async throws {
        let texts = ["a": "a1\n", "b": "b1\n", "c": "c1\n"]
        for optional in ["", #","oneSpelling":true,"joining":false,"refused":{}"#] {
            try await onBoth { device in
                let entries = texts.sorted { $0.key < $1.key }.map { entry(device, $0.key, $0.value) }.joined(separator: ",")
                try await leave(#"{"cursor":3,"\#(device.kind.entries)":{\#(entries)}\#(optional)}"#, on: device, texts: texts)
                try device.write("a", "a2\n")
                try device.remove("b")
                try await device.sync()
                let pushes = await device.pushes()
                let asked = await device.cloud.asked
                XCTAssertEqual(asked, [3])
                XCTAssertEqual(pushes.flatMap { $0.components(separatedBy: ", ") }.sorted(), ["a@1 a2\n", "b@1 (deleted)"], "\(device.kind)")
                XCTAssertEqual(device.disk, ["a": "a2\n", "c": "c1\n"])
                try await assertSettled(device)
            }
        }
    }

    /// What this app writes, key by key: an older app, and the next one, read it.
    func testTheRecordKeepsItsShape() async throws {
        try await onBoth { device in
            try await agree(device, on: ["a": "a1\n"])
            let old = Date(timeIntervalSince1970: 1_000_000)
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: device.vault.url(for: device.kind.path("a")).path)
            try await device.sync()
            XCTAssertEqual(Set(device.record.keys), ["cursor", device.kind.entries, "joining", "oneSpelling"])
            let entries = try XCTUnwrap(device.record[device.kind.entries] as? [String: [String: Any]])
            let saved = try XCTUnwrap(entries[device.kind.path("a")])
            XCTAssertEqual(saved["version"] as? Int, 1)
            XCTAssertEqual(saved["modifiedMs"] as? Int, 1_000_000_000)
            switch device.kind {
            case .notes:
                XCTAssertEqual(Set(saved.keys), ["version", "modifiedMs"])
                let base = device.records.appendingPathComponent("base").appendingPathComponent(CloudFileRules.hash(Data("a.md".utf8)))
                XCTAssertEqual(try String(contentsOf: base, encoding: .utf8), "a1\n")
            case .files:
                XCTAssertEqual(Set(saved.keys), ["version", "modifiedMs", "hash", "size"])
                XCTAssertEqual(saved["hash"] as? String, CloudFileRules.hash(Data("a1\n".utf8)))
                XCTAssertEqual(saved["size"] as? Int, 3)
            }
        }
    }

    /// A question that was on screen when the app closed: the yes after an
    /// update takes what it listed.
    func testASavedQuestionIsAnsweredByTheYes() async throws {
        let texts = ["a": "a1\n", "b": "b1\n", "c": "c1\n"]
        try await onBoth { device in
            let entries = texts.sorted { $0.key < $1.key }.map { entry(device, $0.key, $0.value) }.joined(separator: ",")
            try await leave(#"{"cursor":3,"\#(device.kind.entries)":{\#(entries)},"joining":false,"oneSpelling":true}"#, on: device, texts: texts)
            try Data().write(to: device.records.appendingPathComponent(device.kind.hold))
            try Data(#"{"outgoing":{"deleted":1,"tracked":3,"paths":["\#(device.kind.path("a"))"]}}"#.utf8).write(to: device.records.appendingPathComponent(device.kind.pause))
            try device.remove("a")
            try device.remove("b")
            let paused = try await device.sync(yes: true)
            let pushes = await device.pushes()
            // `b` was not listed. With the hold let go by the yes, one deletion is no wipe.
            XCTAssertEqual(pushes, ["a@1 (deleted), confirmed", "b@1 (deleted)"], "\(device.kind)")
            XCTAssertNil(paused)
            try await assertSettled(device)
        }
    }

    /// The record is gone, or can't be read: this device joins again. No
    /// deletion goes up, and no note or file is doubled.
    func testALostRecordDeletesAndDoublesNothing() async throws {
        for left in [nil, "not a record", "{}"] {
            try await onBoth { device in
                let texts = ["a": "a1\n", "b": "b1\n", "c": "c1\n"]
                try await agree(device, on: texts)
                try device.remove("b")
                try FileManager.default.removeItem(at: device.records.appendingPathComponent(device.kind.record))
                if let left { try Data(left.utf8).write(to: device.records.appendingPathComponent(device.kind.record)) }
                device.relaunch()
                try await device.sync()
                await check(device, pushed: [], disk: texts, versions: ["a": 1, "b": 1, "c": 1])
                try await assertSettled(device)
            }
        }
    }

    /// The app was closed before it wrote its record: the one on disk is from
    /// before the last changes, both ways.
    func testARecordFromBeforeTheLastSyncDeletesAndDoublesNothing() async throws {
        try await onBoth { device in
            try await agree(device, on: ["a": "a1\n", "b": "b1\n", "c": "c1\n"])
            let file = device.records.appendingPathComponent(device.kind.record), before = try Data(contentsOf: file)
            try device.write("a", "a2\n")
            try device.write("new", "n1\n")
            try device.remove("b")
            await device.put("c", "c2\n")
            await device.put("theirs", "t1\n")
            try await device.sync()
            _ = await device.pushes()
            let disk = device.disk
            try before.write(to: file)
            device.relaunch()
            try await device.sync()
            await check(device, pushed: [], disk: disk, versions: ["a": 2, "new": 1, "c": 2, "theirs": 1])
            try await assertSettled(device)
        }
    }

    /// A record that names paths under both spellings of an accent, as the
    /// first ones did: the file is neither deleted nor sent twice.
    func testARecordOfTwoSpellingsDeletesAndDoublesNothing() async throws {
        try await onBoth { device in
            let one = "caff\u{e8}", other = "caffe\u{300}"
            try await leave(#"{"cursor":1,"\#(device.kind.entries)":{\#(entry(device, other, "a1\n", version: 7))}}"#, on: device, texts: [one: "a1\n"])
            try await device.sync()
            XCTAssertEqual(device.disk, [one: "a1\n"])
            let live = await device.live
            XCTAssertEqual(live, [one: "a1\n"])
            XCTAssertEqual(device.versions, [one: 1])
        }
    }

    /// Kore Cloud has no files: nothing goes either way, and a question from before stays.
    func testAKoreCloudWithoutFilesIsLeftAlone() async throws {
        let device = try SyncDevice(.files, in: temp)
        try await agree(device, on: ["a": "a1\n"])
        await device.cloud.setOff()
        try device.write("a", "a2\n")
        let paused = try await device.sync()
        XCTAssertNil(paused)
        await check(device, pushed: [], disk: ["a": "a2\n"], versions: ["a": 1])
    }

    // MARK: Private notes

    private static let secret = "---\nprivate: true\n---\n"

    func testAPrivateNoteStaysAndOneMadePrivateLeaves() async throws {
        let device = try SyncDevice(.notes, in: temp)
        try await agree(device, on: ["a": "a1\n", "b": "b1\n"])
        try device.write("born", Self.secret + "born\n")
        try device.write("a", Self.secret + "a1\n")
        try await device.sync()
        await check(device, pushed: ["a@1 (purged)"], disk: ["born": Self.secret + "born\n", "a": Self.secret + "a1\n", "b": "b1\n"], versions: ["b": 1])
        try await device.sync()
        device.relaunch()
        try await device.sync()
        let pushes = await device.pushes()
        XCTAssertEqual(pushes, [])
    }

    func testAnEditMetByANoteMadePrivateStaysHereOnly() async throws {
        let device = try SyncDevice(.notes, in: temp)
        try await agree(device, on: ["a": "a1\n"])
        try device.write("a", Self.secret + "a1\n\nmine\n")
        await device.put("a", "a1\n\ntheirs\n")
        try await device.flush("a")
        let kept = device.disk["a"] ?? ""
        XCTAssertTrue(kept.hasPrefix(Self.secret) && kept.contains("mine") && kept.contains("theirs"), kept)
        let pushes = await device.pushes()
        XCTAssertEqual(pushes, ["a@1 (purged)", "a@2 (purged)"])
        XCTAssertEqual(device.versions, [:])
    }

    func testANoteMadePublicAgainGoesUp() async throws {
        let device = try SyncDevice(.notes, in: temp)
        try await agree(device, on: ["a": "a1\n"])
        try device.write("a", Self.secret + "a1\n")
        try await device.sync()
        try device.write("a", "a1\n")
        try await device.sync()
        await check(device, pushed: ["a@1 (purged)", "a@0 a1\n"], disk: ["a": "a1\n"], versions: ["a": 3])
        let live = await device.live
        XCTAssertEqual(live, ["a": "a1\n"])
    }

    /// Twenty notes made private at once are still here: nothing is lost, so nothing asks.
    func testManyNotesMadePrivateLeaveWithoutAYes() async throws {
        let device = try SyncDevice(.notes, in: temp)
        try await agreeOnMany(device)
        for name in names(0..<20) { try device.write(name, Self.secret + "hidden\n") }
        let paused = try await device.sync()
        XCTAssertNil(paused)
        XCTAssertFalse(device.has(device.kind.hold))
        let pushes = await device.pushes()
        XCTAssertEqual(pushes.joined().components(separatedBy: "(purged)").count, 21)
        XCTAssertFalse(pushes.joined().contains("hidden"))
        let live = await device.live
        XCTAssertEqual(Set(live.keys), names(20..<40))
    }
}
