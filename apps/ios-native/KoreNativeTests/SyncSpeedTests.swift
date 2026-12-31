import XCTest
@testable import Kore_Native

/// A Kore Cloud in memory that counts what it is asked.
private actor CountingCloud: CloudNotesAPI {
    var pulls = 0
    var pushes: [[String]] = []
    var texts: [String: String] = [:]
    private var versions: [String: Int] = [:]
    /// A push holding this path never gets its answer.
    private var dropped: String?
    /// Runs once, while a push is on its way.
    private var onPush: (@Sendable () throws -> Void)?

    func drop(_ path: String?) { dropped = path }
    func whilePushing(_ run: (@Sendable () throws -> Void)?) { onPush = run }
    /// Another device's write, not pulled yet.
    func put(_ path: String, _ text: String) {
        versions[path, default: 0] += 1
        texts[path] = text
    }

    func changes(since: Int, limit: Int) async throws -> CloudChangePage {
        pulls += 1
        return CloudChangePage(changes: [], cursor: since, more: false)
    }

    func push(_ writes: [CloudWrite], confirmDeletions: Bool) async throws -> CloudPushResult {
        pushes.append(writes.map(\.path))
        let run = onPush
        onPush = nil
        try run?()
        if let dropped, writes.contains(where: { $0.path == dropped }) { throw CloudError.http(500, "") }
        return CloudPushResult(results: writes.map { write in
            let now = versions[write.path, default: 0]
            guard now == write.baseVersion else { return .conflict(version: now, source: texts[write.path]) }
            versions[write.path, default: 0] += 1
            texts[write.path] = write.source
            return .ok(version: versions[write.path]!)
        }, paused: nil)
    }
}

/// An edit on this iPhone reaches Kore Cloud as fast as on Tauri: only what
/// changed goes, and nothing else is looked at first.
final class SyncSpeedTests: XCTestCase {
    private var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("speed-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp.appendingPathComponent("vault"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: temp) }

    private var vault: Vault { Vault(root: temp.appendingPathComponent("vault", isDirectory: true)) }

    private func write(_ path: String, _ text: String) throws {
        let url = vault.url(for: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func engine(_ cloud: CountingCloud) -> CloudSyncEngine {
        CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: temp.appendingPathComponent("state", isDirectory: true)))
    }

    func testAnEditSendsOnlyItselfAndPullsNothing() async throws {
        let cloud = CountingCloud()
        for n in 0..<12 { try write("N\(n).md", "# N\(n)\n") }
        let engine = engine(cloud)
        _ = try await engine.sync()
        let (pulls, pushes) = await (cloud.pulls, cloud.pushes.count)

        try write("N3.md", "# N3\n\nMore.\n")
        // Changed on disk, but nobody said so: an edit's push leaves it alone.
        try write("N4.md", "# N4\n\nUnsaid.\n")
        await engine.localChanged(["N3.md"])
        _ = try await engine.flush()

        let after = await (cloud.pulls, Array(cloud.pushes.dropFirst(pushes)))
        XCTAssertEqual(after.0, pulls, "no pull for an edit")
        XCTAssertEqual(after.1, [["N3.md"]])

        // A pull doesn't look either; the next full cycle finds it.
        _ = try await engine.sync(scan: false)
        var unsaid = await cloud.texts["N4.md"]
        XCTAssertEqual(unsaid, "# N4\n")
        _ = try await engine.sync()
        unsaid = await cloud.texts["N4.md"]
        XCTAssertEqual(unsaid, "# N4\n\nUnsaid.\n")
    }

    /// Twenty notes go at once, five to a push; a push with a deletion goes alone.
    func testPushesGoFourAtATimeAndDeletionsAlone() {
        func write(_ path: String, _ source: String?) -> CloudWrite { CloudWrite(path: path, source: source, baseVersion: 1) }
        let texts = (0..<6).map { [write("\($0).md", "x")] }
        XCTAssertEqual(CloudSyncEngine.groups(texts).map(\.count), [4, 2])
        let mixed = [texts[0], [write("gone.md", nil)], texts[1], texts[2]]
        XCTAssertEqual(CloudSyncEngine.groups(mixed).map(\.count), [1, 1, 2])
    }

    /// Typed while a push was on its way, and that push lost a race: the
    /// newest text is what merges, never the one that was sent.
    func testWhatIsTypedDuringAPushThatConflictsIsKept() async throws {
        let cloud = CountingCloud()
        try write("A.md", "# A\n\nOne.\n\nTwo.\n")
        let engine = engine(cloud)
        _ = try await engine.sync()
        await cloud.put("A.md", "# A\n\nOne.\n\nTwo.\n\nFrom the Mac.\n")
        try write("A.md", "# A\n\nOne typed.\n\nTwo.\n")
        let url = vault.url(for: "A.md")
        await cloud.whilePushing { try "# A\n\nOne typed further.\n\nTwo.\n".write(to: url, atomically: true, encoding: .utf8) }
        await engine.localChanged(["A.md"])
        _ = try await engine.flush()
        let (disk, sent) = (try vault.read("A.md"), await cloud.texts["A.md"])
        XCTAssertTrue(disk.contains("One typed further."), disk)
        XCTAssertTrue(disk.contains("From the Mac."), disk)
        XCTAssertEqual(sent, disk)
    }

    /// One of four pushes lost: the other three are settled, so a line typed
    /// again after them never comes back doubled.
    func testALostPushKeepsTheAnswersOfTheOthers() async throws {
        let cloud = CountingCloud()
        for n in 0..<20 { try write("N\(n).md", "# N\(n)\n") }
        let engine = engine(cloud)
        await cloud.drop("N7.md")
        do { _ = try await engine.sync(); XCTFail("the lost push is an error") } catch {}
        let landed = await cloud.texts.keys.sorted()
        XCTAssertEqual(landed.count, 15)
        let known = await engine.trackedCount
        XCTAssertEqual(known, 15)
        await cloud.drop(nil)
        let before = await cloud.pushes.count
        _ = try await engine.flush()
        let again = await cloud.pushes.dropFirst(before).flatMap { $0 }
        XCTAssertEqual(again.count, 5, "only the lost ones go again")
    }

    func testTheFirstFlushIsAFullCycle() async throws {
        let cloud = CountingCloud()
        try write("A.md", "# A\n")
        _ = try await engine(cloud).flush()
        let (pulls, text) = await (cloud.pulls, cloud.texts["A.md"])
        XCTAssertEqual(pulls, 1)
        XCTAssertEqual(text, "# A\n")
    }

    /// Edits go through after Kore Cloud failed, without waiting for the
    /// backoff, and typing runs no full cycle.
    @MainActor
    func testAnEditGoesRightAfterAFailureAndRunsNoFullCycle() async throws {
        let worker = try FakeWorker(selfRevoke: true)
        let url = try await worker.start()
        defer { worker.stop() }
        let saved = CloudAccess.saved, paired = UserDefaults.standard.string(forKey: "cloud.vault")
        defer { CloudAccess.saved = saved; UserDefaults.standard.set(paired, forKey: "cloud.vault") }
        let store = VaultStore(vault: vault, id: "device:Vaults/Speed-\(UUID().uuidString.prefix(6))")
        let cloud = KoreCloudSync(store: store)
        store.onLocalChange = { cloud.localChanged($0) }
        try await cloud.connect(link: "kore://pair?url=\(url)&code=\(worker.startPairing())")
        for _ in 0..<100 { if case .synced = cloud.status { break }; try await Task.sleep(for: .milliseconds(50)) }
        guard case .synced = cloud.status else { return XCTFail("first sync: \(cloud.status)") }

        worker.failing = true
        cloud.syncSoon(force: true)
        for _ in 0..<100 { if case .failed = cloud.status { break }; try await Task.sleep(for: .milliseconds(50)) }
        guard case .failed = cloud.status else { return XCTFail("the failure shows: \(cloud.status)") }
        worker.failing = false
        let fulls = cloud.runs.fulls, flushes = cloud.runs.flushes

        try write("Typed.md", "# Typed\n")
        store.noteChangedOnDisk("Typed.md")
        let start = ContinuousClock.now
        while !worker.pushed.contains(where: { $0.path == "Typed.md" }), ContinuousClock.now - start < .seconds(5) { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(worker.pushed.contains { $0.path == "Typed.md" })
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(2), "no backoff on an edit")
        XCTAssertEqual(cloud.runs.fulls, fulls, "no full cycle for an edit")
        XCTAssertGreaterThan(cloud.runs.flushes, flushes)
        for _ in 0..<100 { if case .synced = cloud.status { break }; try await Task.sleep(for: .milliseconds(50)) }

        // A write nobody told the store about (the far end of a moved block)
        // goes as fast: the vault says what it wrote.
        try vault.append("Moved here.", to: "Far.md")
        let told = ContinuousClock.now
        while !worker.pushed.contains(where: { $0.path == "Far.md" }), ContinuousClock.now - told < .seconds(5) { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(worker.pushed.contains { $0.path == "Far.md" })
        XCTAssertEqual(cloud.runs.fulls, fulls)

        // A change that can't be named is still compared when a pull starts first.
        try write("Unnamed.md", "# Unnamed\n")
        cloud.localChanged(nil)
        cloud.syncSoon()
        let asked = ContinuousClock.now
        while !worker.pushed.contains(where: { $0.path == "Unnamed.md" }), ContinuousClock.now - asked < .seconds(5) { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(worker.pushed.contains { $0.path == "Unnamed.md" })
        cloud.disconnect()
    }

    /// Moving a folder whose links are rewritten is one change: sync never
    /// sees the old paths gone before it knows the new ones.
    @MainActor
    func testMovingALinkedFolderNeverAsksAboutDeletions() async throws {
        let worker = try FakeWorker(selfRevoke: true)
        let url = try await worker.start()
        defer { worker.stop() }
        let saved = CloudAccess.saved, paired = UserDefaults.standard.string(forKey: "cloud.vault")
        defer { CloudAccess.saved = saved; UserDefaults.standard.set(paired, forKey: "cloud.vault") }
        for n in 0..<25 {
            try write("Old/N\(n).md", "# N\(n)\n")
            try write("Link \(n).md", "See [[Old/N\(n)]]\n")
        }
        let store = VaultStore(vault: vault, id: "device:Vaults/Move-\(UUID().uuidString.prefix(6))")
        await store.load()
        let cloud = KoreCloudSync(store: store)
        store.onLocalChange = { cloud.localChanged($0) }
        try await cloud.connect(link: "kore://pair?url=\(url)&code=\(worker.startPairing())")
        for _ in 0..<100 { if case .synced = cloud.status { break }; try await Task.sleep(for: .milliseconds(50)) }
        guard case .synced = cloud.status else { return XCTFail("first sync: \(cloud.status)") }

        try await store.moveFolder("Old", to: "New")
        let start = ContinuousClock.now
        func landed() -> Bool { (0..<25).allSatisfy { n in worker.pushed.contains { $0.path == "New/N\(n).md" && !$0.deleted } && worker.pushed.contains { $0.path == "Old/N\(n).md" && $0.deleted } } }
        while !landed(), ContinuousClock.now - start < .seconds(10) {
            if case .paused = cloud.status { return XCTFail("a move asked about deletions") }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(landed())
        cloud.disconnect()
    }

    /// The figures for the release gate, against a Kore Cloud on this Mac:
    /// an edit reaches it within a second (the 300 ms typing pause included),
    /// and another device's write is on screen within a second of coming back
    /// to the app, with the pill on Synced the whole time.
    @MainActor
    func testEditsAndOtherDevicesWritesArriveWithinASecond() async throws {
        let worker = try FakeWorker(selfRevoke: true)
        let url = try await worker.start()
        defer { worker.stop() }
        let saved = CloudAccess.saved, paired = UserDefaults.standard.string(forKey: "cloud.vault")
        defer { CloudAccess.saved = saved; UserDefaults.standard.set(paired, forKey: "cloud.vault") }
        let store = VaultStore(vault: vault, id: "device:Vaults/Latency-\(UUID().uuidString.prefix(6))")
        await store.load()
        let cloud = KoreCloudSync(store: store)
        store.onLocalChange = { cloud.localChanged($0) }
        try await cloud.connect(link: "kore://pair?url=\(url)&code=\(worker.startPairing())")
        for _ in 0..<100 { if case .synced = cloud.status { break }; try await Task.sleep(for: .milliseconds(50)) }
        guard case .synced = cloud.status else { return XCTFail("first sync: \(cloud.status)") }
        try await Task.sleep(for: .milliseconds(400))

        try write("Mine.md", "# Mine\n")
        store.noteChangedOnDisk("Mine.md")
        let typed = ContinuousClock.now
        while !worker.pushed.contains(where: { $0.path == "Mine.md" }), ContinuousClock.now - typed < .seconds(5) { try await Task.sleep(for: .milliseconds(10)) }
        let up = ContinuousClock.now - typed

        // The app's own answer to a pulled note, wired as KoreNativeApp does.
        let heard = NotificationCenter.default.addObserver(forName: .koreNoteChangedOnDisk, object: nil, queue: .main) { note in
            MainActor.assumeIsolated { store.heardChangeOnDisk(note) }
        }
        defer { NotificationCenter.default.removeObserver(heard) }
        worker.put("Theirs.md", "# Theirs\n\nFrom the Mac.\n")
        var turned = false
        cloud.resume()
        let back = ContinuousClock.now
        while !store.notes.contains(where: { $0.path == "Theirs.md" }), ContinuousClock.now - back < .seconds(5) {
            if case .syncing = cloud.status { turned = true }
            try await Task.sleep(for: .milliseconds(10))
        }
        let down = ContinuousClock.now - back
        func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }
        print(String(format: "[sync-bench] edit to Kore Cloud %.0f ms, Kore Cloud to screen on return %.0f ms", ms(up), ms(down)))
        XCTAssertLessThan(up, .seconds(1), "edit to Kore Cloud")
        XCTAssertLessThan(down, .seconds(1), "another device's write on screen")
        XCTAssertFalse(turned, "a routine pass on return never shows Syncing")
        cloud.disconnect()
    }

    /// A few notes another device wrote are one change of the list: each used
    /// to draw the lists and read the open note's links again. None goes back up.
    @MainActor
    func testAFewNotesFromKoreCloudChangeTheListOnce() async throws {
        let worker = try FakeWorker(selfRevoke: true)
        let url = try await worker.start()
        defer { worker.stop() }
        let saved = CloudAccess.saved, paired = UserDefaults.standard.string(forKey: "cloud.vault")
        defer { CloudAccess.saved = saved; UserDefaults.standard.set(paired, forKey: "cloud.vault") }
        let store = VaultStore(vault: vault, id: "device:Vaults/Few-\(UUID().uuidString.prefix(6))")
        await store.load()
        let cloud = KoreCloudSync(store: store)
        var told: Set<String> = []
        store.onLocalChange = { cloud.localChanged($0); told.formUnion($0 ?? []) }
        let heard = NotificationCenter.default.addObserver(forName: .koreNoteChangedOnDisk, object: nil, queue: .main) { note in
            MainActor.assumeIsolated { store.heardChangeOnDisk(note) }
        }
        defer { NotificationCenter.default.removeObserver(heard) }
        try await cloud.connect(link: "kore://pair?url=\(url)&code=\(worker.startPairing())")
        for _ in 0..<100 { if case .synced = cloud.status { break }; try await Task.sleep(for: .milliseconds(50)) }
        guard case .synced = cloud.status else { return XCTFail("first sync: \(cloud.status)") }
        try await Task.sleep(for: .milliseconds(400))

        let paths = Set((1...8).map { "Theirs \($0).md" })
        for path in paths { worker.put(path, "# \(path)\n") }
        let revision = store.revision, pushed = worker.pushed.count
        told = []
        cloud.resume()
        let asked = ContinuousClock.now
        while !paths.isSubset(of: store.notes.map(\.path)), ContinuousClock.now - asked < .seconds(5) { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertTrue(paths.isSubset(of: store.notes.map(\.path)))
        XCTAssertEqual(store.revision, revision + 1)
        XCTAssertEqual(told.intersection(paths), paths, "the GitHub copy and the agents' index hear of them")
        XCTAssertEqual(worker.pushed.count, pushed, "what came down never goes back up")
        cloud.disconnect()
    }

    /// Many notes from Kore Cloud land in the list without reading the vault again.
    @MainActor
    func testABigBatchUpdatesOnlyItsRows() async throws {
        for n in 0..<80 { try write("N\(n).md", "# Old \(n)\n") }
        let store = VaultStore(vault: vault, id: "device:Vaults/Batch-\(UUID().uuidString.prefix(6))")
        await store.load()
        let paths = (0..<60).map { "N\($0).md" }
        for path in paths { try write(path, "# New \(path)\n") }
        try write("N79.md", "# Not told\n")
        try FileManager.default.removeItem(at: vault.url(for: "N70.md"))
        try write("daily/2026-12-01.md", "A day\n")
        await store.notesChangedOnDisk(paths + ["daily/2026-12-01.md"], removed: ["N70.md"])
        XCTAssertEqual(store.notes.count, 79)
        XCTAssertEqual(store.notes.first { $0.path == "N5.md" }?.title, "New N5.md")
        XCTAssertEqual(store.notes.first { $0.path == "N79.md" }?.title, "Old 79")
    }

    /// A note made while a batch from Kore Cloud is read stays in the list.
    @MainActor
    func testANoteMadeDuringABatchStaysListed() async throws {
        for n in 0..<80 { try write("N\(n).md", "# Old \(n)\n") }
        let store = VaultStore(vault: vault, id: "device:Vaults/Batch-\(UUID().uuidString.prefix(6))")
        await store.load()
        let paths = (0..<60).map { "N\($0).md" }
        for path in paths { try write(path, "# New \(path)\n") }
        let isRead = expectation(description: "a row of the batch is being read"), hold = DispatchSemaphore(value: 0)
        isRead.assertForOverFulfill = false
        let batch = Task {
            await store.notesChangedOnDisk(paths, removed: []) { vault, path in
                if path == paths[0] { isRead.fulfill(); hold.wait() }
                return vault.indexed(path)
            }
        }
        await fulfillment(of: [isRead], timeout: 10)
        let made = try XCTUnwrap(store.newNote())
        XCTAssertEqual(store.notes.first { $0.path == "N5.md" }?.title, "Old 5", "the batch is still being read")
        // Once for this read, once for the one the new note calls for.
        for _ in 0..<2 { hold.signal() }
        await batch.value
        XCTAssertNotNil(store.note(at: made.path))
        XCTAssertEqual(store.notes.first { $0.path == "N5.md" }?.title, "New N5.md")
    }

    /// The figure for the release gate: from the edit to Kore Cloud holding it,
    /// in a vault of 5,000 notes, without the 300 ms typing pause.
    func testAnEditInAVaultOfFiveThousandIsQuick() async throws {
        let cloud = CountingCloud()
        for n in 0..<5_000 { try write("N\(n).md", "# N\(n)\n") }
        let engine = engine(cloud)
        _ = try await engine.sync()
        var flushes: [Duration] = [], fulls: [Duration] = []
        for n in 0..<7 {
            try write("N\(n).md", "# N\(n)\n\nEdit.\n")
            await engine.localChanged(["N\(n).md"])
            flushes.append(try await ContinuousClock().measure { _ = try await engine.flush() })
            try write("N\(n).md", "# N\(n)\n\nEdit again.\n")
            fulls.append(try await ContinuousClock().measure { _ = try await engine.sync() })
        }
        func ms(_ all: [Duration]) -> Double { Double(all.sorted()[3].components.attoseconds) / 1e15 + Double(all.sorted()[3].components.seconds) * 1000 }
        print(String(format: "[sync-bench] 5,000 notes, median of 7: edit %.1f ms, full cycle (as before) %.1f ms", ms(flushes), ms(fulls)))
        XCTAssertLessThan(ms(flushes), 50)
    }
}
