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
        let changes = rows.filter { $0.value.seq > since }.sorted { $0.value.seq < $1.value.seq }
            .map { CloudFileChange(path: $0.key, hash: $0.value.hash, size: $0.value.size, version: $0.value.version) }
        return CloudFileChangePage(changes: changes, cursor: seq, more: false)
    }

    func pushFiles(_ writes: [CloudFileWrite], confirmDeletions: Bool) async throws -> CloudFilePushResult {
        var results: [CloudFileWriteResult] = []
        for write in writes {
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

    func uploadBlob(_ hash: String, _ bytes: Data) async throws {
        if blobs[hash] == nil { uploads += 1 }
        blobs[hash] = bytes
    }

    func downloadBlob(_ hash: String) async throws -> Data {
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

    func testChangedHereAndThereKeepsThisDevicesBytes() async throws {
        let cloud = FakeFileCloud()
        await cloud.put("a.pdf", Data("one".utf8))
        let sync = engine(cloud)
        _ = try await sync.sync()
        await cloud.put("a.pdf", Data("theirs".utf8))
        try await Task.sleep(for: .milliseconds(20))
        try write("a.pdf", "mine")
        _ = try await sync.sync()
        XCTAssertEqual(read("a.pdf"), "mine")
        let row = await cloud.rows["a.pdf"]
        XCTAssertEqual(row?.hash, CloudFileRules.hash(Data("mine".utf8)))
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
