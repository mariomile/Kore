import XCTest
@testable import Kore_Native

/// A Kore Cloud in memory: compare-and-swap writes and every deletion it took.
private actor SwitchCloud: CloudNotesAPI {
    struct Row { var source: String?; var version: Int; var seq: Int }
    var rows: [String: Row] = [:]
    var seq = 0
    var deleted: [String] = []

    func put(_ path: String, _ source: String?) {
        seq += 1
        rows[path] = Row(source: source, version: (rows[path]?.version ?? 0) + 1, seq: seq)
    }

    var live: [String] { rows.filter { $0.value.source != nil }.map(\.key).sorted() }

    func changes(since: Int, limit: Int) async throws -> CloudChangePage {
        let changes = rows.filter { $0.value.seq > since }.sorted { $0.value.seq < $1.value.seq }
            .map { CloudChange(path: $0.key, source: $0.value.source, version: $0.value.version, seq: $0.value.seq, author: nil) }
        return CloudChangePage(changes: changes, cursor: seq, more: false)
    }

    func push(_ writes: [CloudWrite], confirmDeletions: Bool) async throws -> CloudPushResult {
        var results: [CloudWriteResult] = []
        for write in writes {
            let row = rows[write.path]
            let current = row?.version ?? 0
            guard current == write.baseVersion || (row?.source == nil && write.baseVersion == 0) else {
                results.append(.conflict(version: current, source: row?.source))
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

/// iCloud's listing as a test sets it; nil is "still gathering".
private struct FakeListing: VaultListing {
    let snap: VaultListingSnapshot?
    func snapshot() async -> VaultListingSnapshot? { snap }
}

/// Mario's iPhone, 2026-12-13: Kore Native switched to the shared iCloud
/// vault paused on "deleting 3,404 of 4,598 notes". The sync state was one
/// per Kore Cloud, not per vault, so the old vault's 4,598 agreed notes were
/// read against a half-landed iCloud folder. These pin the three guards.
final class VaultSwitchSyncTests: XCTestCase {
    private var temp: URL!
    private let access = CloudAccess(url: "https://cloud.example", key: "k", deviceId: "iphone-1", deviceName: "iPhone")

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("switch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temp)
    }

    private func vault(_ name: String, notes: [String: String]) throws -> Vault {
        let root = temp.appendingPathComponent(name, isDirectory: true)
        for (path, text) in notes {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return Vault(root: root)
    }

    /// The state folder this vault gets with `access`, moved under the test's temp.
    private func state(for vault: Vault) -> CloudSyncState {
        CloudSyncState(folder: temp.appendingPathComponent("state", isDirectory: true)
            .appendingPathComponent(CloudSyncState.folder(for: access, vault: vault.root).lastPathComponent, isDirectory: true))
    }

    private static func notes(_ count: Int, prefix: String = "Note") -> [String: String] {
        Dictionary(uniqueKeysWithValues: (1...count).map { ("\(prefix) \($0).md", "# \(prefix) \($0)\n") })
    }

    func testEachVaultHasItsOwnState() throws {
        let a = try vault("A", notes: [:]), b = try vault("B", notes: [:])
        XCTAssertNotEqual(CloudSyncState.folder(for: access, vault: a.root), CloudSyncState.folder(for: access, vault: b.root))
        XCTAssertEqual(CloudSyncState.folder(for: access, vault: a.root),
                       CloudSyncState.folder(for: access, vault: a.root.appendingPathComponent("x/..", isDirectory: true)))
        let other = CloudAccess(url: "https://other.example", key: "k", deviceId: "iphone-1", deviceName: "iPhone")
        XCTAssertNotEqual(CloudSyncState.folder(for: access, vault: a.root), CloudSyncState.folder(for: other, vault: a.root))
    }

    /// The device vault synced 40 notes; the iCloud vault opened next holds
    /// 10 of them. Nothing is deleted anywhere, and the iCloud vault gets the rest.
    func testSwitchingToAnotherVaultStartsAFreshSyncThatDeletesNothing() async throws {
        let cloud = SwitchCloud()
        let all = Self.notes(40)
        let device = try vault("Device", notes: all)
        _ = try await CloudSyncEngine(cloud: cloud, vault: device, state: state(for: device)).sync()
        let synced = await cloud.live
        XCTAssertEqual(synced.count, 40)

        let ten = Dictionary(uniqueKeysWithValues: all.sorted { $0.key < $1.key }.prefix(10).map { ($0.key, $0.value) })
        let shared = try vault("iCloud", notes: ten)
        let paused = try await CloudSyncEngine(cloud: cloud, vault: shared, state: state(for: shared)).sync()
        XCTAssertNil(paused)
        let deleted = await cloud.deleted
        XCTAssertEqual(deleted, [])
        let afterSwitch = await cloud.live
        XCTAssertEqual(afterSwitch, synced)
        XCTAssertEqual(Set(shared.markdownPaths().map(\.path)), Set(all.keys))
    }

    /// The same vault, already synced, reopened while iCloud lists only part
    /// of it: nothing runs until the listing is complete, then the notes iCloud
    /// knows but has not landed are still there, never deletions.
    func testAPartlyListedICloudFolderNeverSendsDeletions() async throws {
        let cloud = SwitchCloud()
        let all = Self.notes(30)
        let shared = try vault("iCloud", notes: all)
        _ = try await CloudSyncEngine(cloud: cloud, vault: shared, state: state(for: shared)).sync()
        // iCloud on this device has landed 5 of the 30 files so far.
        let landing = all.keys.sorted().dropFirst(5)
        for path in landing { try FileManager.default.removeItem(at: shared.url(for: path)) }

        let gathering = CloudSyncEngine(cloud: cloud, vault: shared, state: state(for: shared), listing: FakeListing(snap: nil))
        do {
            _ = try await gathering.sync()
            XCTFail("a sync before iCloud finished listing the folder must wait")
        } catch is CloudSyncEngine.WaitingForICloud {}

        let listed = VaultListingSnapshot(known: Set(all.keys), downloading: landing.count)
        let paused = try await CloudSyncEngine(cloud: cloud, vault: shared, state: state(for: shared), listing: FakeListing(snap: listed)).sync()
        XCTAssertNil(paused)
        var deleted = await cloud.deleted
        XCTAssertEqual(deleted, [])
        // Not rewritten from Kore Cloud over iCloud's own copy either.
        XCTAssertEqual(shared.markdownPaths().count, 5)

        // Still downloading, iCloud no longer lists one: kept for later, not sent.
        let gone = landing.first!
        let oneGone = VaultListingSnapshot(known: Set(all.keys).subtracting([gone]), downloading: landing.count - 1)
        _ = try await CloudSyncEngine(cloud: cloud, vault: shared, state: state(for: shared), listing: FakeListing(snap: oneGone)).sync()
        deleted = await cloud.deleted
        XCTAssertEqual(deleted, [])

        // Everything landed and the note truly gone: that one deletion goes up.
        for path in landing where path != gone { try all[path]!.write(to: shared.url(for: path), atomically: true, encoding: .utf8) }
        let settled = VaultListingSnapshot(known: Set(all.keys).subtracting([gone]), downloading: 0)
        _ = try await CloudSyncEngine(cloud: cloud, vault: shared, state: state(for: shared), listing: FakeListing(snap: settled)).sync()
        deleted = await cloud.deleted
        XCTAssertEqual(deleted, [gone])
    }

    /// Connecting a vault to a Kore Cloud that already holds notes: the first
    /// sync only pulls and merges. Notes missing here are written, notes only
    /// here go up, nothing is deleted in Kore Cloud.
    func testAFreshConnectToAPopulatedCloudOnlyPullsAndMerges() async throws {
        let cloud = SwitchCloud()
        for (path, text) in Self.notes(50) { await cloud.put(path, text) }
        await cloud.put("Gone.md", nil)
        let mine = try vault("Phone", notes: Self.notes(3, prefix: "Mine").merging(["Note 1.md": "# Mine\n"]) { $1 })
        let paused = try await CloudSyncEngine(cloud: cloud, vault: mine, state: state(for: mine)).sync()
        XCTAssertNil(paused)
        let deleted = await cloud.deleted
        XCTAssertEqual(deleted, [])
        let live = await cloud.live
        XCTAssertEqual(live.count, 53)
        XCTAssertEqual(Set(mine.markdownPaths().map(\.path)), Set(live))
        // Joining: Kore Cloud's text wins, this vault's copy is in its trash.
        XCTAssertEqual(try String(contentsOf: mine.url(for: "Note 1.md"), encoding: .utf8), "# Note 1\n")
        let trash = mine.root.appendingPathComponent(".trash")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: trash.path).contains { $0.hasPrefix("Note 1") })
    }
}
