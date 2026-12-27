import XCTest
@testable import Kore_Native

/// A Kore Cloud in memory: blobs by hash and one row per path, with the
/// Worker's compare-and-swap rule (files.ts).
private actor FakeFileCloud: CloudFileAPI {
    struct Row { var hash: String?; var size: Int; var version: Int; var seq: Int }
    var blobs: [String: Data] = [:]
    var rows: [String: Row] = [:]
    var seq = 0
    var off = false
    var uploads = 0
    var pageSize = Int.max
    /// Deletions Kore Cloud marked as half of a move: path → where it went.
    var moved: [String: String] = [:]

    func setPageSize(_ size: Int) { pageSize = size }
    /// Writes the Worker refuses, by path, with its reason.
    var refusals: [String: String] = [:]
    func refuse(_ path: String, _ reason: String?) { refusals[path] = reason }

    /// Another device moving a file.
    func move(_ path: String, to target: String) {
        let bytes = rows[path]?.hash.flatMap { blobs[$0] }
        put(path, nil)
        put(target, bytes)
        moved[path] = target
    }

    func setOff(_ value: Bool) { off = value }

    /// Another device's write.
    func put(_ path: String, _ bytes: Data?) {
        seq += 1
        let hash = bytes.map(CloudFileRules.hash)
        if let bytes, let hash { blobs[hash] = bytes }
        rows[path] = Row(hash: hash, size: bytes?.count ?? 0, version: (rows[path]?.version ?? 0) + 1, seq: seq)
    }

    func fileChanges(since: Int, limit: Int) async throws -> CloudFileChangePage? {
        if off { return nil }
        let after = rows.filter { $0.value.seq > since }.sorted { $0.value.seq < $1.value.seq }
        let page = after.prefix(min(limit, pageSize))
        let changes = page.map { CloudFileChange(path: $0.key, hash: $0.value.hash, size: $0.value.size, version: $0.value.version, movedTo: moved[$0.key]) }
        let more = page.count < after.count
        return CloudFileChangePage(changes: changes, cursor: more ? page.last!.value.seq : seq, more: more)
    }

    func pushFiles(_ writes: [CloudFileWrite], confirmDeletions: Bool) async throws -> CloudFilePushResult {
        var results: [CloudFileWriteResult] = []
        for write in writes {
            if let reason = refusals[write.path] { results.append(.rejected(reason: reason)); continue }
            let row = rows[write.path]
            let current = row?.version ?? 0
            let deleted = row?.hash == nil
            guard current == write.baseVersion || (deleted && write.baseVersion == 0) else {
                results.append(.conflict(version: current, hash: row?.hash, size: row?.size ?? 0))
                continue
            }
            if let hash = write.hash, blobs[hash] == nil { results.append(.rejected(reason: "missingBlob")); continue }
            seq += 1
            rows[write.path] = Row(hash: write.hash, size: write.size, version: current + 1, seq: seq)
            results.append(.ok(version: current + 1))
        }
        return CloudFilePushResult(results: results, paused: nil)
    }

    /// Blobs on their way now, and the most there were at once.
    private var underway = 0
    private(set) var mostUnderway = 0
    private(set) var downloads = 0
    /// Blobs arrive together, once this many are on their way.
    private var convoy = 1
    private var waiting: [CheckedContinuation<Void, Never>] = []
    func arriveTogether(_ count: Int) { convoy = count }

    private func travel() async {
        underway += 1
        mostUnderway = max(mostUnderway, underway)
        if waiting.count + 1 < convoy {
            // Never for good: with too few on their way, the count says so.
            let late = Task { try await Task.sleep(for: .seconds(2)); arrive() }
            await withCheckedContinuation { waiting.append($0) }
            late.cancel()
        } else {
            arrive()
            // Time for one more to set out, if the app sends it.
            try? await Task.sleep(for: .milliseconds(20))
        }
        underway -= 1
    }

    private func arrive() {
        waiting.forEach { $0.resume() }
        waiting = []
    }

    /// As the app's client: asks first, and sends what isn't stored yet.
    func uploadBlob(_ hash: String, _ bytes: Data) async throws {
        if blobs[hash] != nil { return }
        uploads += 1
        await travel()
        blobs[hash] = bytes
    }

    /// What happens on this device while a file is on its way, once.
    private var duringDownload: (@Sendable () -> Void)?
    func duringNextDownload(_ happens: @escaping @Sendable () -> Void) { duringDownload = happens }

    func downloadBlob(_ hash: String) async throws -> Data {
        downloads += 1
        await travel()
        duringDownload?()
        duringDownload = nil
        guard let bytes = blobs[hash] else { throw CloudError.http(404, "") }
        return bytes
    }

    /// A row pointing at a blob Kore Cloud no longer has.
    func putBroken(_ path: String) {
        seq += 1
        rows[path] = Row(hash: String(repeating: "0", count: 64), size: 1, version: 1, seq: seq)
    }
}

final class CloudFileSyncTests: XCTestCase {
    private var root: URL!
    private var vault: Vault!
    private var stateFile: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        vault = Vault(root: root)
        stateFile = root.deletingLastPathComponent().appendingPathComponent("state-\(UUID().uuidString).json")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: stateFile)
    }

    private func engine(_ cloud: FakeFileCloud) -> CloudFileSyncEngine {
        CloudFileSyncEngine(cloud: cloud, vault: vault, state: CloudFileState(file: stateFile))
    }

    private func write(_ path: String, _ text: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func read(_ path: String) -> String? {
        (try? Data(contentsOf: root.appendingPathComponent(path))).map { String(decoding: $0, as: UTF8.self) }
    }

    func testRulesMatchKore() {
        XCTAssertTrue(CloudFileRules.isSyncedFilePath("assets/Scan.PDF"))
        XCTAssertTrue(CloudFileRules.isSyncedFilePath("photos/a.heic"))
        XCTAssertFalse(CloudFileRules.isSyncedFilePath("notes/a.md"))
        XCTAssertFalse(CloudFileRules.isSyncedFilePath(".trash/a.pdf"))
        XCTAssertFalse(CloudFileRules.isSyncedFilePath("bin/tool.exe"))
        XCTAssertFalse(CloudFileRules.isSyncedFilePath("noext"))
    }

    func testUploadsANewFileOnce() async throws {
        let cloud = FakeFileCloud()
        try write("assets/a.pdf", "pdf bytes")
        try write("assets/b.pdf", "pdf bytes")
        _ = try await engine(cloud).sync()
        let rows = await cloud.rows, uploads = await cloud.uploads
        XCTAssertEqual(rows["assets/a.pdf"]?.hash, CloudFileRules.hash(Data("pdf bytes".utf8)))
        XCTAssertNotNil(rows["assets/b.pdf"])
        XCTAssertEqual(uploads, 1, "two paths with the same bytes store one blob")
    }

    /// A page of small files doesn't wait for each answer in turn, either way.
    func testAFewFilesTravelAtOnce() async throws {
        let down = FakeFileCloud(), up = FakeFileCloud()
        for n in 0..<12 { await down.put("img/\(n).png", Data("\(n)".utf8)) }
        await down.arriveTogether(4)
        await up.arriveTogether(4)
        _ = try await engine(down).sync()
        let downloading = await down.mostUnderway
        XCTAssertEqual(downloading, 4)
        for n in 0..<12 { XCTAssertEqual(read("img/\(n).png"), "\(n)") }

        try FileManager.default.removeItem(at: stateFile)
        _ = try await engine(up).sync()
        let uploading = await up.mostUnderway, rows = await up.rows
        XCTAssertEqual(uploading, 4)
        XCTAssertEqual(rows.count, 12)
    }

    /// A run cut short keeps the heavy files that had come: they go one at a time.
    func testHeavyFilesTravelAlone() async throws {
        let cloud = FakeFileCloud()
        for n in 0..<3 { await cloud.put("video/\(n).mov", Data(repeating: UInt8(n), count: 1_100_000)) }
        _ = try await engine(cloud).sync()
        let most = await cloud.mostUnderway
        XCTAssertEqual(most, 1)
        XCTAssertNotNil(read("video/2.mov"))
    }

    /// One that can't come stops the pull there, as when they came one by
    /// one: what is before it landed, and the next sync asks again.
    func testAFileThatCannotComeLetsTheOnesBeforeItLand() async throws {
        let cloud = FakeFileCloud()
        for n in 0..<3 { await cloud.put("img/\(n).png", Data("\(n)".utf8)) }
        await cloud.putBroken("img/broken.png")
        await cloud.put("img/after.png", Data("after".utf8))
        await cloud.put("img/last.png", Data("last".utf8))
        let engine = engine(cloud)
        do { _ = try await engine.sync(); XCTFail("the broken download is reported") } catch {}
        for n in 0..<3 { XCTAssertEqual(read("img/\(n).png"), "\(n)") }
        XCTAssertNil(read("img/after.png"))
        // While it stays broken, each sync asks for it and for nothing after it.
        let asked = await cloud.downloads
        for _ in 0..<3 { _ = try? await engine.sync() }
        let again = await cloud.downloads
        XCTAssertEqual(again, asked + 3)
        await cloud.put("img/broken.png", Data("mended".utf8))
        _ = try await engine.sync()
        XCTAssertEqual(read("img/broken.png"), "mended")
        XCTAssertEqual(read("img/after.png"), "after")
    }

    func testDownloadsAndDeletesToTrash() async throws {
        let cloud = FakeFileCloud()
        await cloud.put("img/cat.png", Data("cat".utf8))
        let sync = engine(cloud)
        _ = try await sync.sync()
        XCTAssertEqual(read("img/cat.png"), "cat")
        await cloud.put("img/cat.png", nil)
        _ = try await sync.sync()
        XCTAssertNil(read("img/cat.png"))
        XCTAssertEqual(read(".trash/cat.png"), "cat", "a deletion from Kore Cloud stays recoverable here")
    }

    func testJoiningTakesKoreCloudsBytes() async throws {
        let cloud = FakeFileCloud()
        await cloud.put("a.pdf", Data("theirs".utf8))
        try write("a.pdf", "mine")
        _ = try await engine(cloud).sync()
        XCTAssertEqual(read("a.pdf"), "theirs")
        XCTAssertEqual(read(".trash/a.pdf"), "mine")
    }

    /// Kore Cloud keeps one version of a file, so both survive only as two
    /// files: this device's in place, the other's beside it, both sent up.
    func testChangedHereAndThereKeepsBothFiles() async throws {
        let cloud = FakeFileCloud()
        await cloud.put("a.pdf", Data("one".utf8))
        let sync = engine(cloud)
        _ = try await sync.sync()
        await cloud.put("a.pdf", Data("theirs".utf8))
        try await Task.sleep(for: .milliseconds(20))
        try write("a.pdf", "mine")
        _ = try await sync.sync()
        XCTAssertEqual(read("a.pdf"), "mine")
        XCTAssertEqual(read("a (conflict).pdf"), "theirs")
        let rows = await cloud.rows
        XCTAssertEqual(rows["a.pdf"]?.hash, CloudFileRules.hash(Data("mine".utf8)))
        XCTAssertEqual(rows["a (conflict).pdf"]?.hash, CloudFileRules.hash(Data("theirs".utf8)))

        // Settled: the next syncs make no more copies.
        _ = try await sync.sync()
        XCTAssertNil(read("a (conflict 2).pdf"))
    }

    /// The other device's file lands after this one's pull: the push learns
    /// of it, and keeps both all the same.
    func testAPushThatLosesTheRaceKeepsBothFiles() async throws {
        let cloud = FakeFileCloud()
        await cloud.put("a.pdf", Data("one".utf8))
        let sync = engine(cloud)
        _ = try await sync.sync()
        await cloud.put("a.pdf", Data("theirs".utf8))
        try await Task.sleep(for: .milliseconds(20))
        try write("a.pdf", "mine")
        await sync.localChanged(["a.pdf"])
        _ = try await sync.flush()
        XCTAssertEqual(read("a.pdf"), "mine")
        XCTAssertEqual(read("a (conflict).pdf"), "theirs")
        _ = try await sync.sync()
        let rows = await cloud.rows
        XCTAssertEqual(rows["a.pdf"]?.hash, CloudFileRules.hash(Data("mine".utf8)))
        XCTAssertEqual(rows["a (conflict).pdf"]?.hash, CloudFileRules.hash(Data("theirs".utf8)))
    }

    /// Once joined, a file with a name another device used too is a new
    /// file: it stays beside theirs, and outlives the deletion of theirs.
    func testAFileBornHereIsNeverTakenForAnOldCopy() async throws {
        let cloud = FakeFileCloud()
        await cloud.put("seed.png", Data("seed".utf8))
        let sync = engine(cloud)
        _ = try await sync.sync() // joined
        await cloud.put("scan.pdf", Data("theirs".utf8))
        await cloud.put("memo.m4a", Data("theirs".utf8))
        await cloud.put("memo.m4a", nil)
        try write("scan.pdf", "mine")
        try write("memo.m4a", "mine")
        _ = try await sync.sync()
        XCTAssertEqual(read("scan.pdf"), "mine")
        XCTAssertEqual(read("scan (conflict).pdf"), "theirs")
        XCTAssertEqual(read("memo.m4a"), "mine")
        let memo = await cloud.rows["memo.m4a"]
        XCTAssertEqual(memo?.hash, CloudFileRules.hash(Data("mine".utf8)))
    }

    /// Edited here while the other device's version was downloading.
    func testAnEditDuringADownloadIsKept() async throws {
        let cloud = FakeFileCloud()
        await cloud.put("board.canvas", Data("one".utf8))
        let sync = engine(cloud)
        _ = try await sync.sync()
        try await Task.sleep(for: .milliseconds(20))
        await cloud.put("board.canvas", Data("theirs".utf8))
        let file = root.appendingPathComponent("board.canvas")
        await cloud.duringNextDownload { try? Data("mine, just now".utf8).write(to: file) }
        _ = try await sync.sync()
        XCTAssertEqual(read("board.canvas"), "mine, just now")
        XCTAssertEqual(read("board (conflict).canvas"), "theirs")
    }

    func testAConflictCopyNeverLandsOnAnother() throws {
        try write("img/a.png", "mine")
        let first = Data("first".utf8), second = Data("second".utf8)
        XCTAssertEqual(ConflictCopy.place(for: first, beside: "img/a.png", in: root), "img/a (conflict).png")
        try write("img/a (conflict).png", "first")
        XCTAssertEqual(ConflictCopy.place(for: first, beside: "img/a.png", in: root), "img/a (conflict).png", "the same bytes need no second copy")
        XCTAssertEqual(ConflictCopy.place(for: second, beside: "img/a.png", in: root), "img/a (conflict 2).png")
    }

    func testDeletedHereChangedThereComesBack() async throws {
        let cloud = FakeFileCloud()
        await cloud.put("a.pdf", Data("one".utf8))
        let sync = engine(cloud)
        _ = try await sync.sync()
        try FileManager.default.removeItem(at: root.appendingPathComponent("a.pdf"))
        await cloud.put("a.pdf", Data("two".utf8))
        _ = try await sync.sync()
        XCTAssertEqual(read("a.pdf"), "two")
    }

    /// Deletions split over feed pages are one wipe: the guard adds them up.
    func testDeletionsOverManyPagesAddUpForTheGuard() async throws {
        let cloud = FakeFileCloud()
        for n in 0..<40 { await cloud.put("attachments/\(n).png", Data("\(n)".utf8)) }
        let engine = engine(cloud)
        _ = try await engine.sync()
        for n in 0..<30 { await cloud.put("attachments/\(n).png", nil) }
        await cloud.setPageSize(10)
        guard case .incoming(let deleted, let tracked, let paths) = try await engine.sync() else { return XCTFail("the wipe is held") }
        XCTAssertEqual(deleted, 30, "the whole wipe, not the page that crossed the line")
        XCTAssertEqual(Set(paths), Set((0..<30).map { "attachments/\($0).png" }))
        XCTAssertEqual(tracked, 40)
        XCTAssertEqual((0..<30).filter { read("attachments/\($0).png") != nil }.count, 30, "not one lands before the yes")
    }

    /// Joining trashes a file Kore Cloud deleted even with no agreed bytes, so
    /// files this device never tracked count too.
    func testFilesNeverTrackedHereCountForTheGuard() async throws {
        let cloud = FakeFileCloud()
        for n in 0..<20 {
            await cloud.put("attachments/\(n).png", Data("\(n)".utf8))
            await cloud.put("attachments/\(n).png", nil)
            try write("attachments/\(n).png", "still here")
        }
        guard case .incoming(let deleted, _, _) = try await engine(cloud).sync() else { return XCTFail("the wipe is held") }
        XCTAssertEqual(deleted, 20)
        XCTAssertEqual(read("attachments/3.png"), "still here")
    }

    /// Moving a folder takes nothing away, whichever device does it.
    func testMovingAFolderOfFilesNeverPauses() async throws {
        let cloud = FakeFileCloud()
        for n in 0..<30 { try write("attachments/\(n).png", "\(n)") }
        let sync = engine(cloud)
        _ = try await sync.sync()
        try FileManager.default.moveItem(at: root.appendingPathComponent("attachments"), to: root.appendingPathComponent("photos"))
        let outgoing = try await sync.sync()
        XCTAssertNil(outgoing)
        let gone = await cloud.rows["attachments/3.png"]
        XCTAssertNil(gone?.hash)
        for n in 0..<30 { await cloud.move("photos/\(n).png", to: "media/\(n).png") }
        let incoming = try await sync.sync()
        XCTAssertNil(incoming)
        XCTAssertEqual(read("media/3.png"), "3")
        XCTAssertNil(read("photos/3.png"))
    }

    /// Another device renames a file changing only its capitals: a Mac's disk
    /// holds one file under both names, and it stays, here and in Kore Cloud.
    func testAMoveOfCapitalsKeepsTheFile() async throws {
        try XCTSkipUnless(CapitalsOnDisk.of(FileManager.default.temporaryDirectory) == .oneFile, "only a Mac's disk takes both names for one file")
        let cloud = FakeFileCloud()
        try write("attachments/photo.png", "a photo")
        let sync = engine(cloud)
        _ = try await sync.sync()
        await cloud.move("attachments/photo.png", to: "attachments/Photo.png")
        _ = try await sync.sync()
        _ = try await sync.sync()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("attachments").path), ["Photo.png"])
        let live = await cloud.rows.filter { $0.value.hash != nil }.map(\.key)
        XCTAssertEqual(live, ["attachments/Photo.png"])
    }

    /// Renamed here, only its capitals: Kore Cloud keeps one file, not both names.
    func testARenameOfCapitalsHereLeavesOneFile() async throws {
        try XCTSkipUnless(CapitalsOnDisk.of(FileManager.default.temporaryDirectory) == .oneFile, "only a Mac's disk takes both names for one file")
        let cloud = FakeFileCloud()
        try write("attachments/photo.png", "a photo")
        let sync = engine(cloud)
        _ = try await sync.sync()
        XCTAssertTrue(renameOnDisk(root.appendingPathComponent("attachments/photo.png"), root.appendingPathComponent("attachments/Photo.png")))
        _ = try await sync.sync()
        _ = try await sync.sync()
        let live = await cloud.rows.filter { $0.value.hash != nil }.map(\.key)
        XCTAssertEqual(live, ["attachments/Photo.png"])
        XCTAssertEqual(read("attachments/Photo.png"), "a photo")
    }

    /// Kore Cloud deletes a file this device never had, under a name whose
    /// file is another: that one stays, and no second copy goes up.
    func testADeletionUnderOtherCapitalsBringsNoSecondFile() async throws {
        try XCTSkipUnless(CapitalsOnDisk.of(FileManager.default.temporaryDirectory) == .oneFile, "only a Mac's disk takes both names for one file")
        let cloud = FakeFileCloud()
        try write("attachments/photo.png", "a photo")
        let sync = engine(cloud)
        _ = try await sync.sync()
        await cloud.put("attachments/Photo.png", Data("another".utf8))
        await cloud.put("attachments/Photo.png", nil)
        _ = try await sync.sync()
        let live = await cloud.rows.filter { $0.value.hash != nil }.map(\.key)
        XCTAssertEqual(live, ["attachments/photo.png"])
        XCTAssertEqual(read("attachments/photo.png"), "a photo")
    }

    /// An incoming wipe waits for the user: a new photo doesn't clear the question.
    func testANewFileKeepsAnIncomingWipesQuestion() async throws {
        let cloud = FakeFileCloud()
        for n in 0..<30 { await cloud.put("attachments/\(n).png", Data("\(n)".utf8)) }
        let engine = engine(cloud)
        _ = try await engine.sync()
        for n in 0..<30 { await cloud.put("attachments/\(n).png", nil) }
        guard case .incoming = try await engine.sync(scan: false) else { return XCTFail("the wipe is held") }
        try write("attachments/new.png", "new")
        await engine.localChanged(["attachments/new.png"])
        guard case .incoming = try await engine.flush() else { return XCTFail("the question stays") }
        XCTAssertEqual(read("attachments/3.png"), "3")
    }

    /// As for notes: the pause repeats, whole, until the yes.
    func testARetryWithoutAYesNeverLetsTheRestOfAWipeThrough() async throws {
        let cloud = FakeFileCloud()
        for n in 0..<40 { await cloud.put("attachments/\(n).png", Data("\(n)".utf8)) }
        _ = try await engine(cloud).sync()
        for n in 0..<25 { await cloud.put("attachments/\(n).png", nil) }
        await cloud.setPageSize(10)
        func here() -> Int { (0..<40).filter { read("attachments/\($0).png") != nil }.count }
        for _ in 0..<3 {
            guard case .incoming(25, 40, _) = try await engine(cloud).sync() else { return XCTFail("the wipe is held") }
            XCTAssertEqual(here(), 40)
        }
        let done = try await engine(cloud).sync(confirmDeletions: true)
        XCTAssertNil(done)
        XCTAssertEqual(here(), 15)
    }

    /// A yes to files leaving Kore Cloud says nothing about a wipe coming in.
    func testAYesToDeletionsHereIsNotAYesToAWipeComingIn() async throws {
        let cloud = FakeFileCloud()
        for n in 0..<60 { try write("attachments/\(n).png", "\(n)") }
        let engine = engine(cloud)
        _ = try await engine.sync()
        for n in 0..<25 { try FileManager.default.removeItem(at: root.appendingPathComponent("attachments/\(n).png")) }
        guard case .outgoing(let deleted, _, _) = try await engine.sync() else { return XCTFail("the deletions wait") }
        XCTAssertEqual(deleted, 25)
        for n in 30..<55 { await cloud.put("attachments/\(n).png", nil) }
        guard case .incoming = try await engine.sync(confirmDeletions: true) else { return XCTFail("the wipe is asked on its own") }
        XCTAssertEqual(read("attachments/40.png"), "40")
    }

    func testUndoingADeletionSurvivesItsOwnEcho() async throws {
        let cloud = FakeFileCloud()
        try write("attachments/a.png", "a")
        let engine = engine(cloud)
        _ = try await engine.sync()
        try FileManager.default.removeItem(at: root.appendingPathComponent("attachments/a.png"))
        await engine.localChanged(["attachments/a.png"])
        _ = try await engine.flush()
        let gone = await cloud.rows["attachments/a.png"]
        XCTAssertNil(gone?.hash)
        try write("attachments/a.png", "a")
        _ = try await engine.sync()
        XCTAssertEqual(read("attachments/a.png"), "a")
        let back = await cloud.rows["attachments/a.png"]
        XCTAssertNotNil(back?.hash)
    }

    /// A yes covers the files listed: more that went in Kore Cloud since
    /// pause again, with the whole list, and none leaves before that yes.
    func testAYesToAnIncomingWipeTakesOnlyTheFilesShown() async throws {
        let cloud = FakeFileCloud()
        for n in 0..<60 { await cloud.put("attachments/\(n).png", Data("\(n)".utf8)) }
        _ = try await engine(cloud).sync()
        for n in 0..<25 { await cloud.put("attachments/\(n).png", nil) }
        guard case .incoming(25, _, _) = try await engine(cloud).sync() else { return XCTFail("the wipe is held") }
        for n in 25..<50 { await cloud.put("attachments/\(n).png", nil) }
        guard case .incoming(50, _, let listed) = try await engine(cloud).sync(confirmDeletions: true) else { return XCTFail("asked again") }
        XCTAssertEqual(listed.count, 50)
        XCTAssertEqual((0..<60).filter { read("attachments/\($0).png") != nil }.count, 60)
        let done = try await engine(cloud).sync(confirmDeletions: true)
        XCTAssertNil(done)
        XCTAssertEqual((0..<60).filter { read("attachments/\($0).png") != nil }.count, 10)
    }

    /// A file Kore Cloud refuses stays listed with its reason and goes up on
    /// a later full sync once Kore Cloud takes it.
    func testAFileKoreCloudRefusesStaysListedAndGoesUpLater() async throws {
        let cloud = FakeFileCloud()
        try write("attachments/scan.pdf", "scan")
        await cloud.refuse("attachments/scan.pdf", "larger than Kore Cloud stores (95 MB)")
        _ = try await engine(cloud).sync()
        let refused = await engine(cloud).refused
        XCTAssertEqual(refused, ["attachments/scan.pdf": "larger than Kore Cloud stores (95 MB)"])
        await cloud.refuse("attachments/scan.pdf", nil)
        let again = engine(cloud)
        _ = try await again.sync()
        let row = await cloud.rows["attachments/scan.pdf"]
        XCTAssertNotNil(row?.hash)
        let cleared = await again.refused
        XCTAssertEqual(cleared, [:])
    }

    func testOffWorkerDoesNothing() async throws {
        let cloud = FakeFileCloud()
        await cloud.setOff(true)
        try write("a.pdf", "mine")
        _ = try await engine(cloud).sync()
        let rows = await cloud.rows
        XCTAssertTrue(rows.isEmpty)
    }

    func testAFailingDownloadStillUploadsThisDevicesFiles() async throws {
        let cloud = FakeFileCloud()
        await cloud.putBroken("broken.pdf")
        try write("photo.jpg", "jpeg")
        do { _ = try await engine(cloud).sync(); XCTFail("the broken download is reported") } catch {}
        let rows = await cloud.rows
        XCTAssertNotNil(rows["photo.jpg"]?.hash, "this iPhone's photo went up anyway")
    }

    func testAFileWrittenAgainWithTheSameDateGoesUp() async throws {
        let cloud = FakeFileCloud(), sync = engine(cloud)
        try write("photo.jpg", "one")
        _ = try await sync.sync()
        try FileManager.default.writeKeepingDate("two", to: root.appendingPathComponent("photo.jpg"))
        _ = try await sync.sync()
        let row = await cloud.rows["photo.jpg"]
        XCTAssertEqual(row?.hash, CloudFileRules.hash(Data("two".utf8)))
    }

    func testAnOffloadedICloudFileIsNotADeletion() async throws {
        let cloud = FakeFileCloud()
        await cloud.put("img/cat.png", Data("cat".utf8))
        let sync = engine(cloud)
        _ = try await sync.sync()
        try FileManager.default.removeItem(at: root.appendingPathComponent("img/cat.png"))
        try write("img/.cat.png.icloud", "placeholder")
        _ = try await sync.sync()
        let row = await cloud.rows["img/cat.png"]
        XCTAssertNotNil(row?.hash, "still in Kore Cloud")
    }
}
