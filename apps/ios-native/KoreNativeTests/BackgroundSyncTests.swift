import XCTest
@testable import Kore_Native

/// A Kore Cloud in memory for the background runs.
private actor WakeCloud: CloudNotesAPI {
    struct Row { var source: String?; var version: Int; var seq: Int }
    var rows: [String: Row] = [:]
    var seq = 0
    var deleted: [String] = []
    /// Each page waits this long (a slow link), so a run can be cut off.
    var delay: Duration = .zero

    func setDelay(_ value: Duration) { delay = value }

    func put(_ path: String, _ source: String?) {
        seq += 1
        rows[path] = Row(source: source, version: (rows[path]?.version ?? 0) + 1, seq: seq)
    }

    func text(_ path: String) -> String? { rows[path]?.source }

    func changes(since: Int, limit: Int) async throws -> CloudChangePage {
        if delay > .zero { try await Task.sleep(for: delay) }
        let all = rows.filter { $0.value.seq > since }.sorted { $0.value.seq < $1.value.seq }
        let page = Array(all.prefix(limit))
        let changes = page.map { CloudChange(path: $0.key, source: $0.value.source, version: $0.value.version, seq: $0.value.seq, author: nil) }
        return CloudChangePage(changes: changes, cursor: page.last?.value.seq ?? since, more: all.count > page.count)
    }

    func push(_ writes: [CloudWrite], confirmDeletions: Bool) async throws -> CloudPushResult {
        var results: [CloudWriteResult] = []
        for write in writes {
            let current = rows[write.path]?.version ?? 0
            guard current == write.baseVersion || (rows[write.path]?.source == nil && write.baseVersion == 0) else {
                results.append(.conflict(version: current, source: rows[write.path]?.source))
                continue
            }
            if write.source == nil { deleted.append(write.path) }
            seq += 1
            rows[write.path] = Row(source: write.source, version: current + 1, seq: seq)
            results.append(.ok(version: current + 1))
        }
        return CloudPushResult(results: results, paused: nil)
    }
}

/// Kore Cloud while the app is closed: iOS's wake, its time limit, and the
/// rule that a background run deletes nothing on either side.
final class BackgroundSyncTests: XCTestCase {
    private var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("wake-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp.appendingPathComponent("vault"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temp)
    }

    private var vault: Vault { Vault(root: temp.appendingPathComponent("vault", isDirectory: true)) }

    private func engine(_ cloud: WakeCloud) -> CloudSyncEngine {
        CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: temp.appendingPathComponent("state", isDirectory: true)))
    }

    private func write(_ path: String, _ text: String) throws {
        try text.write(to: vault.url(for: path), atomically: true, encoding: .utf8)
    }

    private func read(_ path: String) -> String? { try? String(contentsOf: vault.url(for: path), encoding: .utf8) }

    // MARK: Scheduling

    func testAWakeIsAskedOnlyWithKoreCloudAndNoSoonerThanTheInterval() throws {
        XCTAssertNil(BackgroundSync.request(cloudOn: false))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let request = try XCTUnwrap(BackgroundSync.request(now: now, cloudOn: true))
        XCTAssertEqual(request.identifier, BackgroundSync.identifier)
        XCTAssertEqual(request.earliestBeginDate, now.addingTimeInterval(15 * 60))
    }

    func testTheIdentifierIsOneInfoPlistPermits() throws {
        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
        XCTAssertTrue(permitted?.contains(BackgroundSync.identifier) == true)
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        XCTAssertTrue(modes?.contains("fetch") == true)
    }

    @MainActor
    func testARunPastItsTimeIsCancelledAndReportsUnfinished() async {
        let start = ContinuousClock.now
        let finished = await BackgroundSync.run(limit: .milliseconds(100)) {
            try? await Task.sleep(for: .seconds(30))
            return !Task.isCancelled
        }
        XCTAssertFalse(finished)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(5))
    }

    @MainActor
    func testARunInTimeReportsFinished() async {
        let finished = await BackgroundSync.run(limit: .seconds(5)) { true }
        XCTAssertTrue(finished)
    }

    // MARK: Guards

    /// Edits come down and go up while the app is closed.
    func testABackgroundRunPullsAndPushesEdits() async throws {
        let cloud = WakeCloud()
        try write("Mac.md", "# Mac\n")
        _ = try await engine(cloud).sync()
        await cloud.put("Mac.md", "# Mac\n\nNew line from the Mac.\n")
        try write("Phone.md", "# Phone\n")

        _ = try await engine(cloud).sync(background: true)
        XCTAssertEqual(read("Mac.md"), "# Mac\n\nNew line from the Mac.\n")
        let up = await cloud.text("Phone.md")
        XCTAssertEqual(up, "# Phone\n")
    }

    /// A silent push announcing what this device already pulled is no news;
    /// the next write is.
    func testAPushIsNewsOnlyUntilItsChangeIsPulled() async throws {
        let cloud = WakeCloud()
        await cloud.put("Mac.md", "# Mac\n")
        let sync = engine(cloud)
        _ = try await sync.sync()
        let seen = await cloud.seq
        let cursor = await sync.cursor
        XCTAssertFalse(PushWake(seq: seen).isNews(after: cursor))

        await cloud.put("Mac.md", "# Mac\n\nAgain.\n")
        let next = await cloud.seq
        XCTAssertTrue(PushWake(seq: next).isNews(after: cursor))
        _ = try await sync.sync(background: true)
        let after = await sync.cursor
        XCTAssertFalse(PushWake(seq: next).isNews(after: after))
        XCTAssertEqual(read("Mac.md"), "# Mac\n\nAgain.\n")
    }

    /// A note deleted on the Mac stays here until the app is open; then it
    /// goes to the trash as any other deletion.
    func testABackgroundRunNeverTrashesANoteHere() async throws {
        let cloud = WakeCloud()
        try write("Old.md", "# Old\n")
        _ = try await engine(cloud).sync()
        await cloud.put("Old.md", nil)

        _ = try await engine(cloud).sync(background: true)
        XCTAssertEqual(read("Old.md"), "# Old\n", "kept while in the background")

        _ = try await engine(cloud).sync()
        XCTAssertNil(read("Old.md"), "applied once the app is open")
    }

    /// A note deleted here goes up only from the app, never from a wake.
    func testABackgroundRunNeverDeletesInKoreCloud() async throws {
        let cloud = WakeCloud()
        try write("Gone.md", "# Gone\n")
        _ = try await engine(cloud).sync()
        try FileManager.default.removeItem(at: vault.url(for: "Gone.md"))

        let paused = try await engine(cloud).sync(background: true)
        XCTAssertNil(paused)
        var deleted = await cloud.deleted
        XCTAssertEqual(deleted, [])

        _ = try await engine(cloud).sync()
        deleted = await cloud.deleted
        XCTAssertEqual(deleted, ["Gone.md"])
    }

    /// A held deletion stays held through a wake: the yes after it still
    /// confirms what the user was shown.
    func testAHeldDeletionStaysHeldThroughABackgroundRun() async throws {
        let cloud = WakeCloud()
        for n in 1...40 { try write("Note \(n).md", "# Note \(n)\n") }
        _ = try await engine(cloud).sync()
        for n in 1...30 { try FileManager.default.removeItem(at: vault.url(for: "Note \(n).md")) }
        let paused = try await engine(cloud).sync()
        guard case .outgoing(_, _, let shown) = paused else { return XCTFail("expected an outgoing pause") }

        _ = try await engine(cloud).sync(background: true)
        var deleted = await cloud.deleted
        XCTAssertEqual(deleted, [])

        _ = try await engine(cloud).sync(confirmDeletions: true)
        deleted = await cloud.deleted
        XCTAssertEqual(Set(deleted), Set(shown))
    }

    /// Cut off mid-run: nothing is lost, and the next run picks up.
    func testACancelledRunLosesNothing() async throws {
        let cloud = WakeCloud()
        for n in 1...450 { await cloud.put("N\(n).md", "# N\(n)\n") }
        await cloud.setDelay(.milliseconds(200))
        let sync = engine(cloud)
        let run = Task { try await sync.sync(background: true) }
        try await Task.sleep(for: .milliseconds(300))
        run.cancel()
        do {
            _ = try await run.value
            XCTFail("expected the run to stop")
        } catch is CancellationError {}
        let partway = vault.markdownPaths().count
        XCTAssertLessThan(partway, 450)

        await cloud.setDelay(.zero)
        _ = try await engine(cloud).sync()
        XCTAssertEqual(vault.markdownPaths().count, 450)
    }
}
