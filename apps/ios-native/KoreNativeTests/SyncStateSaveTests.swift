import XCTest
@testable import Kore_Native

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
}
