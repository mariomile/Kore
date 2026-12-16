import XCTest
@testable import Kore_Native

/// A Kore Cloud in memory for notes, with the Worker's compare-and-swap rule
/// and its mass-deletion guard: deletions inside one window that add up to a
/// mass deletion are refused (`massDeletion`) and the push says it paused.
private actor FakeNotesCloud: CloudNotesAPI {
    struct Row { var source: String?; var version: Int; var seq: Int }
    var rows: [String: Row] = [:]
    var seq = 0
    /// Deletions the guard let through in the current window.
    var windowDeletions = 0
    /// Every deletion that landed, in order.
    var deleted: [String] = []
    /// Refuse every deletion (as after the window filled up).
    var refuseDeletions = false

    func setRefuseDeletions(_ value: Bool) { refuseDeletions = value }

    func put(_ path: String, _ source: String?) {
        seq += 1
        rows[path] = Row(source: source, version: (rows[path]?.version ?? 0) + 1, seq: seq)
    }

    var live: Int { rows.values.filter { $0.source != nil }.count }

    func changes(since: Int, limit: Int) async throws -> CloudChangePage {
        let changes = rows.filter { $0.value.seq > since }.sorted { $0.value.seq < $1.value.seq }
            .map { CloudChange(path: $0.key, source: $0.value.source, version: $0.value.version, seq: $0.value.seq, author: nil) }
        return CloudChangePage(changes: changes, cursor: seq, more: false)
    }

    func push(_ writes: [CloudWrite], confirmDeletions: Bool) async throws -> CloudPushResult {
        var results: [CloudWriteResult] = []
        var held = 0
        for write in writes {
            let row = rows[write.path]
            let current = row?.version ?? 0
            guard current == write.baseVersion || (row?.source == nil && write.baseVersion == 0) else {
                results.append(.conflict(version: current, source: row?.source))
                continue
            }
            if write.source == nil, !confirmDeletions,
               refuseDeletions || CloudSyncEngine.isMassDeletion(windowDeletions + 1) {
                held += 1
                results.append(.rejected(reason: CloudClient.massDeletion))
                continue
            }
            if write.source == nil { windowDeletions += 1; deleted.append(write.path) }
            seq += 1
            rows[write.path] = Row(source: write.source, version: current + 1, seq: seq)
            results.append(.ok(version: current + 1))
        }
        return CloudPushResult(results: results, paused: held > 0 ? .init(deleted: held, tracked: live) : nil)
    }
}

final class DeletionHoldTests: XCTestCase {
    private var root: URL!
    private var stateFolder: URL!
    private var vault: Vault!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("hold-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        stateFolder = FileManager.default.temporaryDirectory.appendingPathComponent("hold-state-\(UUID().uuidString)", isDirectory: true)
        vault = Vault(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: stateFolder)
    }

    private func engine(_ cloud: FakeNotesCloud) -> CloudSyncEngine {
        CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: stateFolder))
    }

    private func write(_ path: String, _ text: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// iOS evicting a note: the file becomes its hidden `.Name.md.icloud` placeholder.
    private func evict(_ path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.moveItem(at: url, to: Vault.evicted(url))
    }

    private func remove(_ path: String) throws {
        try FileManager.default.removeItem(at: root.appendingPathComponent(path))
    }

    /// `n` notes on disk, synced up.
    private func seeded(_ n: Int, folder: String = "Notes") async throws -> (FakeNotesCloud, [String]) {
        let cloud = FakeNotesCloud()
        let paths = (0..<n).map { String(format: "\(folder)/Note %03d.md", $0) }
        for path in paths { try write(path, "# \(path)\n") }
        let paused = try await engine(cloud).sync()
        XCTAssertNil(paused)
        let live = await cloud.live
        XCTAssertEqual(live, n)
        return (cloud, paths)
    }

    // MARK: The hold itself (mass-deletion.test.ts)

    private struct W { let deleted: Bool }
    private func writes(_ deleted: Int, _ kept: Int) -> [W] {
        Array(repeating: W(deleted: true), count: deleted) + Array(repeating: W(deleted: false), count: kept)
    }

    func testLetsAFewDeletionsThrough() {
        var hold = DeletionHold()
        let (send, held) = hold.split(writes(3, 2), isDeletion: \.deleted)
        XCTAssertEqual(send.count, 5)
        XCTAssertEqual(held.count, 0)
    }

    func testKeepsAMassDeletionBackAsOneSetAndLetsTheRestThrough() {
        var hold = DeletionHold()
        let (send, held) = hold.split(writes(150, 2), isDeletion: \.deleted)
        XCTAssertEqual(send.count, 2)
        XCTAssertEqual(held.count, 150)
    }

    func testTwentyDeletionsWaitAndNineteenGo() {
        var hold = DeletionHold()
        XCTAssertEqual(hold.split(writes(19, 1), isDeletion: \.deleted).held.count, 0)
        XCTAssertEqual(hold.split(writes(20, 1), isDeletion: \.deleted).held.count, 20)
    }

    func testKeepsHoldingEvenSmallDeletionsUntilTheUserSaysYes() {
        var hold = DeletionHold()
        hold.hold()
        XCTAssertEqual(hold.split(writes(1, 1), isDeletion: \.deleted).held.count, 1)
        hold.release()
        XCTAssertEqual(hold.split(writes(1, 1), isDeletion: \.deleted).held.count, 0)
    }

    // MARK: The engine

    func testAnEvictedNoteIsNeverDeleted() async throws {
        let (cloud, paths) = try await seeded(5)
        try evict(paths[1])
        try evict(paths[3])
        let paused = try await engine(cloud).sync()
        XCTAssertNil(paused)
        let deleted = await cloud.deleted, live = await cloud.live
        XCTAssertEqual(deleted, [])
        XCTAssertEqual(live, 5)
    }

    func testEvictingMostOfTheVaultDeletesNothing() async throws {
        let (cloud, paths) = try await seeded(250)
        for path in paths.prefix(200) { try evict(path) }
        let paused = try await engine(cloud).sync()
        XCTAssertNil(paused)
        let deleted = await cloud.deleted
        XCTAssertEqual(deleted, [])
    }

    func test150DeletionsSendNoneAndPause() async throws {
        let (cloud, paths) = try await seeded(400)
        for path in paths.prefix(150) { try remove(path) }
        let paused = try await engine(cloud).sync()
        guard case .outgoing(let deleted, let tracked, let held)? = paused else { return XCTFail("expected a pause, got \(String(describing: paused))") }
        XCTAssertEqual(deleted, 150)
        XCTAssertEqual(tracked, 400)
        XCTAssertEqual(held, Array(paths.prefix(150)).sorted())
        let sent = await cloud.deleted
        XCTAssertEqual(sent, [], "a mass deletion must not trickle out in batches")
        // Syncing again, and again, still sends none.
        for _ in 0..<3 { _ = try await engine(cloud).sync() }
        let after = await cloud.deleted
        XCTAssertEqual(after, [])
    }

    /// 20 of 400 is far below a quarter of the vault: the size no longer matters.
    func testTwentyDeletionsPauseInABigVaultAndGoAfterTheYes() async throws {
        let (cloud, paths) = try await seeded(400)
        for path in paths.prefix(20) { try remove(path) }
        let paused = try await engine(cloud).sync()
        guard case .outgoing(let deleted, _, let held)? = paused else { return XCTFail("expected a pause, got \(String(describing: paused))") }
        XCTAssertEqual(deleted, 20)
        XCTAssertEqual(held, Array(paths.prefix(20)))
        let sent = await cloud.deleted
        XCTAssertEqual(sent, [])
        let confirmed = try await engine(cloud).sync(confirmDeletions: true)
        XCTAssertNil(confirmed)
        let after = await cloud.deleted
        XCTAssertEqual(Set(after), Set(paths.prefix(20)))
    }

    func testAfterKoreCloudHoldsOneDeletionLaterOnesStayHeld() async throws {
        let (cloud, paths) = try await seeded(40)
        await cloud.setRefuseDeletions(true)
        try remove(paths[0])
        let first = try await engine(cloud).sync()
        guard case .outgoing? = first else { return XCTFail("expected the server's pause") }
        // The window frees up; a new engine (the app relaunched) must keep holding.
        await cloud.setRefuseDeletions(false)
        try remove(paths[1])
        let second = try await engine(cloud).sync()
        guard case .outgoing(let deleted, _, let held)? = second else { return XCTFail("expected the hold to stay") }
        XCTAssertEqual(deleted, 2)
        XCTAssertEqual(held, [paths[0], paths[1]])
        let sent = await cloud.deleted
        XCTAssertEqual(sent, [])
        // The user's yes sends them and ends the hold.
        let confirmed = try await engine(cloud).sync(confirmDeletions: true)
        XCTAssertNil(confirmed)
        let afterYes = await cloud.deleted
        XCTAssertEqual(Set(afterYes), [paths[0], paths[1]])
        try remove(paths[2])
        let later = try await engine(cloud).sync()
        XCTAssertNil(later)
        let last = await cloud.deleted
        XCTAssertTrue(last.contains(paths[2]))
    }

    func testAnUnreachableVaultFolderDeletesNothing() async throws {
        let (cloud, _) = try await seeded(10)
        try FileManager.default.removeItem(at: root)
        _ = try await engine(cloud).sync()
        let sent = await cloud.deleted
        XCTAssertEqual(sent, [])
    }

    func testFuzzOnlyRealDeletionsGoOut() async throws {
        var generator = SeededGenerator(seed: 0xC0FFEE)
        for round in 0..<6 {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: stateFolder)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let (cloud, paths) = try await seeded(200, folder: "R\(round)")
            var shuffled = paths
            shuffled.shuffle(using: &generator)
            let realCount = Int.random(in: 0..<20, using: &generator)
            let evictCount = Int.random(in: 0..<150, using: &generator)
            let real = Set(shuffled.prefix(realCount))
            let evicted = Set(shuffled.dropFirst(realCount).prefix(evictCount))
            for path in real { try remove(path) }
            for path in evicted { try evict(path) }
            let paused = try await engine(cloud).sync()
            XCTAssertNil(paused, "round \(round)")
            let sent = await cloud.deleted
            XCTAssertEqual(Set(sent), real, "round \(round): only notes deleted here may be deleted there")
            XCTAssertTrue(Set(sent).isDisjoint(with: evicted), "round \(round)")
        }
    }
}

/// A repeatable random sequence for the fuzz test (SplitMix64).
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
