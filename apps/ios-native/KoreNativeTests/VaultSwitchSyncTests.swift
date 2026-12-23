import XCTest
@testable import Kore_Native

/// A Kore Cloud in memory: compare-and-swap writes and every deletion it took.
private actor SwitchCloud: CloudNotesAPI {
    struct Row { var source: String?; var version: Int; var seq: Int }
    var rows: [String: Row] = [:]
    var seq = 0
    var deleted: [String] = []
    /// Every path a device sent up, deletions included.
    var pushed: [String] = []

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
            pushed.append(write.path)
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

/// Mario's iPhone, 2026-12-13: Kore Native switched to the shared iCloud
/// vault paused on "deleting 3,404 of 4,598 notes". The sync state was one
/// per Kore Cloud, not per vault, so the old vault's 4,598 agreed notes were
/// read against a half-landed iCloud folder. These pin the guards: a state
/// per vault, Kore Cloud only on this iPhone, a new vault that only pulls.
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

    /// Kore Native reinstalled on Mario's iPhone, Kore Cloud holding his
    /// ~4,600 notes: the new vault on this iPhone starts empty, or with the
    /// untouched starter notes `connect` removes. Its first sync pulls every
    /// note and sends nothing: no deletion, no starter note, no write at all.
    func testAFreshVaultJoiningA4600NoteCloudPullsEverythingAndPushesNothing() async throws {
        let cloud = SwitchCloud()
        let all = Self.notes(4600)
        for (path, text) in all { await cloud.put(path, text) }
        let seeded = try vault("Seeded", notes: [:])
        seeded.seedIfEmpty()
        XCTAssertFalse(seeded.markdownPaths().isEmpty)
        seeded.removeUntouchedStarterNotes()
        for phone in [try vault("Empty", notes: [:]), seeded] {
            let paused = try await CloudSyncEngine(cloud: cloud, vault: phone, state: state(for: phone)).sync()
            XCTAssertNil(paused)
            XCTAssertEqual(Set(phone.markdownPaths().map(\.path)), Set(all.keys))
        }
        let deleted = await cloud.deleted, pushed = await cloud.pushed
        XCTAssertEqual(deleted, [])
        XCTAssertEqual(pushed, [])
        let live = await cloud.live
        XCTAssertEqual(live.count, 4600)
    }

    /// A vault started before the app was called Kore holds the older welcome
    /// note: untouched it goes too, with one word added it stays.
    func testTheEarlierWelcomeNoteCountsAsUntouched() throws {
        let earlier = """
        # Welcome to Kore Native

        This is a **prototype**: the same vault of plain Markdown files, drawn with native iPhone views.

        - [ ] Open a note, type, and go back
        - [x] Every change is saved to the vault on disk
        - Links like [[Ideas]] keep working in Obsidian and in Kore on the Mac

        > Speed first: the list, the editor and the save are all native.
        """
        XCTAssertEqual(try vault("Earlier", notes: ["Welcome.md": earlier]).removeUntouchedStarterNotes(), ["Welcome.md"])
        XCTAssertEqual(try vault("Edited", notes: ["Welcome.md": earlier + "\nMine"]).removeUntouchedStarterNotes(), [])
    }

    /// Kore Cloud never syncs a vault in iCloud Drive (Mario, 2026-12-13): an
    /// install paired with one pauses on the move to this iPhone, a vault here syncs.
    @MainActor
    func testKoreCloudPausesOnAnICloudVaultAndSyncsOneOnThisIPhone() throws {
        let saved = CloudAccess.saved, paired = UserDefaults.standard.string(forKey: "cloud.vault")
        defer {
            CloudAccess.saved = saved
            UserDefaults.standard.set(paired, forKey: "cloud.vault")
        }
        CloudAccess.saved = access
        let icloud = VaultStore(vault: try vault("iCloud", notes: [:]), id: "icloud:Notes")
        KoreCloudSync.pair(vaultID: icloud.vaultID)
        let onICloud = KoreCloudSync(store: icloud)
        XCTAssertTrue(onICloud.connected)
        XCTAssertEqual(onICloud.status, .needsDeviceVault)
        onICloud.resume()
        XCTAssertEqual(onICloud.status, .needsDeviceVault)
        XCTAssertEqual(SyncRow.need(onICloud.status), .paused)

        let device = VaultStore(vault: try vault("Phone", notes: [:]), id: "device:Vaults/Notes")
        KoreCloudSync.pair(vaultID: device.vaultID)
        let onPhone = KoreCloudSync(store: device)
        XCTAssertTrue(onPhone.connected)
        XCTAssertEqual(onPhone.status, .off)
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
