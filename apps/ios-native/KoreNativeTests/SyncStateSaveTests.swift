import XCTest
@testable import Kore_Native

/// A Kore Cloud that takes what it is sent and has nothing new to say.
private struct QuietCloud: CloudNotesAPI, CloudFileAPI {
    func changes(since: Int, limit: Int) async throws -> CloudChangePage { CloudChangePage(changes: [], cursor: since, more: false) }
    func push(_ writes: [CloudWrite], confirmDeletions: Bool) async throws -> CloudPushResult {
        CloudPushResult(results: writes.map { _ in .ok(version: 1) }, paused: nil)
    }
    func fileChanges(since: Int, limit: Int) async throws -> CloudFileChangePage? { CloudFileChangePage(changes: [], cursor: since, more: false) }
    func pushFiles(_ writes: [CloudFileWrite], confirmDeletions: Bool) async throws -> CloudFilePushResult {
        CloudFilePushResult(results: writes.map { _ in .ok(version: 1) }, paused: nil)
    }
    func uploadBlob(_ hash: String, _ bytes: Data) async throws {}
    func downloadBlob(_ hash: String) async throws -> Data { throw CloudError.badLink }
}

/// A sync record is marked saved only once it is on disk (Astra report 02):
/// a failed write stays dirty and the next save, with no new change, writes
/// it. And a deletion hold that could not be written still holds.
final class SyncStateSaveTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("sync-state-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        lock(false)
        try? FileManager.default.removeItem(at: folder)
    }

    /// The folder read-only (true) or writable again.
    private func lock(_ locked: Bool) {
        try? FileManager.default.setAttributes([.posixPermissions: locked ? 0o555 : 0o755], ofItemAtPath: folder.path)
    }

    func testNotesRecordStaysDirtyUntilItIsWritten() {
        let state = CloudSyncState(folder: folder)
        state.setCursor(42)
        lock(true)
        XCTAssertFalse(state.save(), "the write fails")
        XCTAssertEqual(CloudSyncState(folder: folder).cursor, 0, "nothing on disk yet")
        lock(false)
        XCTAssertTrue(state.save(), "the next save, with no new change, writes it")
        XCTAssertEqual(CloudSyncState(folder: folder).cursor, 42)
    }

    func testFilesRecordStaysDirtyUntilItIsWritten() {
        let file = folder.appendingPathComponent("files.json")
        let state = CloudFileState(file: file)
        state.setCursor(7)
        state.remember("assets/a.png", .init(version: 1, hash: "h", size: 3, modifiedMs: 0))
        lock(true)
        XCTAssertFalse(state.save())
        lock(false)
        XCTAssertTrue(state.save())
        let reopened = CloudFileState(file: file)
        XCTAssertEqual(reopened.cursor, 7)
        XCTAssertEqual(reopened.synced("assets/a.png")?.hash, "h")
    }

    func testAnUnchangedRecordIsNotRewritten() throws {
        let state = CloudSyncState(folder: folder)
        state.setCursor(3)
        XCTAssertTrue(state.save())
        lock(true)
        XCTAssertTrue(state.save(), "nothing to write is not a failure")
    }

    /// The check every few seconds, with no news either way: the records name
    /// every note and file of the vault, and stay as they are.
    func testACheckWithNoNewsWritesNoRecord() async throws {
        try await checkTwiceWithNoNews(written: Date(timeIntervalSince1970: 500_000))
    }

    /// The same right after a file was written, when its date isn't kept yet.
    func testACheckRightAfterAWriteWritesNoRecord() async throws {
        try await checkTwiceWithNoNews(written: Date())
    }

    private func checkTwiceWithNoNews(written day: Date) async throws {
        let root = folder.appendingPathComponent("vault", isDirectory: true), records = folder.appendingPathComponent("records", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["One.md", "cat.png"] {
            let file = root.appendingPathComponent(name)
            try Data("# One\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: day], ofItemAtPath: file.path)
        }
        let notes = CloudSyncEngine(cloud: QuietCloud(), vault: Vault(root: root), state: CloudSyncState(folder: records))
        let files = CloudFileSyncEngine(cloud: QuietCloud(), vault: Vault(root: root), state: CloudFileState(file: records.appendingPathComponent("files.json")))
        _ = try await notes.sync()
        _ = try await files.sync()
        // Any write from here on makes the file again, with today's date.
        let longAgo = Date(timeIntervalSince1970: 1_000_000)
        let written = ["index.json", "files.json"].map { records.appendingPathComponent($0).path }
        for path in written { try FileManager.default.setAttributes([.modificationDate: longAgo], ofItemAtPath: path) }
        for scan in [true, false] {
            _ = try await notes.sync(scan: scan)
            _ = try await files.sync(scan: scan)
        }
        let age = Date().timeIntervalSince(day)
        try XCTSkipIf(age < 60 && age > FileDate.step, "too slow: the date was old enough to keep by now")
        for path in written {
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date, longAgo, path)
        }
    }

    /// An older files record is put in the one spelling once: kept on disk,
    /// though no cursor moves with it.
    func testAnOlderFilesRecordIsRewrittenOnce() throws {
        let file = folder.appendingPathComponent("files.json")
        try Data(#"{"cursor":7,"files":{"assets/caffe\u0300.png":{"version":4,"hash":"h","size":3,"modifiedMs":5}}}"#.utf8).write(to: file)
        let state = CloudFileState(file: file)
        state.setCursor(7)
        XCTAssertTrue(state.save())
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("oneSpelling"))
        let reopened = CloudFileState(file: file)
        XCTAssertEqual(reopened.cursor, 7)
        XCTAssertEqual(reopened.synced("assets/caff\u{e8}.png")?.version, 0)
    }

    func testAHoldThatCannotBeWrittenStillHolds() {
        let state = CloudSyncState(folder: folder)
        lock(true)
        state.holdingDeletions = true
        XCTAssertTrue(state.holdingDeletions, "kept in memory when the flag can't be written")
        lock(false)
        state.holdingDeletions = false
        XCTAssertFalse(state.holdingDeletions, "the user's yes lets go of it")
    }

    func testAFileHoldThatCannotBeWrittenStillHolds() {
        let state = CloudFileState(file: folder.appendingPathComponent("files.json"))
        lock(true)
        state.holdingDeletions = true
        XCTAssertTrue(state.holdingDeletions)
        lock(false)
        state.holdingDeletions = true
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("files-holding-deletions").path), "written once it can be")
        state.holdingDeletions = false
        XCTAssertFalse(state.holdingDeletions)
    }

    func testAFilesDateIsKeptOnlyOnceItIsOld() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = now.addingTimeInterval(-60), fresh = now.addingTimeInterval(-1), ahead = now.addingTimeInterval(3600)
        XCTAssertTrue(FileDate.isKept(FileDate.kept(old, now: now), old))
        XCTAssertTrue(FileDate.isKept(FileDate.kept(ahead, now: now), ahead))
        XCTAssertFalse(FileDate.isKept(FileDate.kept(old, now: now), fresh))
        XCTAssertFalse(FileDate.isKept(FileDate.kept(fresh, now: now), fresh))
        XCTAssertFalse(FileDate.isKept(0, Date(timeIntervalSince1970: 0)))
        XCTAssertFalse(FileDate.isKept(nil, old))
    }
}
