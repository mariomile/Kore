import XCTest
@testable import Kore_Native

/// Native sync against a local Worker (`wrangler dev`), never a real one:
/// notes sync cleanly whatever the Worker, and attachments sync only when
/// `/info` says `files: true`. Skipped unless the runner sets
/// KORE_WORKER (the local URL), KORE_WORKER_KEY and KORE_WORKER_FILES
/// ("absent", "false" or "true": what that Worker's `/info` should say).
final class LocalWorkerTests: XCTestCase {
    func testNotesSyncAndFilesFollowInfo() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["KORE_WORKER"], let key = env["KORE_WORKER_KEY"] else { throw XCTSkip("no local Worker") }
        let expected = env["KORE_WORKER_FILES"] ?? "absent"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("worker-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("assets"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "# One\n\nFirst note.\n".write(to: root.appendingPathComponent("One.md"), atomically: true, encoding: .utf8)
        try "Second note with [[One]].\n".write(to: root.appendingPathComponent("Two.md"), atomically: true, encoding: .utf8)
        try Data(repeating: 7, count: 2048).write(to: root.appendingPathComponent("assets/picture.png"))
        let vault = Vault(root: root)
        let access = CloudAccess(url: url, key: key, deviceId: "test-\(UUID().uuidString.prefix(8))", deviceName: "Native test")

        // Notes: a clean pass, whatever the Worker's version or bindings.
        let notes = CloudSyncEngine(access: access, vault: vault, listing: nil)
        let paused = try await notes.sync()
        XCTAssertNil(paused)
        let tracked = await notes.trackedCount
        XCTAssertGreaterThanOrEqual(tracked, 2)

        // Files: only on `files: true`, as KoreCloudSync gates them.
        let info = await CloudClient(access: access).info()
        XCTAssertNotNil(info)
        XCTAssertEqual(info?.files, expected == "true")
        if info?.files == true {
            let files = CloudFileSyncEngine(access: access, vault: vault, listing: nil)
            _ = try await files.sync()
            let page = try await CloudClient(access: access).fileChanges(since: 0)
            XCTAssertTrue(page?.changes.contains { $0.path == "assets/picture.png" } == true)
        }
    }
}
