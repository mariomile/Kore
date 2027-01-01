import XCTest
@testable import Kore_Native

/// A path as Kore Cloud compares it: byte by byte. A Swift dictionary keyed
/// by String takes both spellings of an accented letter for one key and
/// hides exactly what these tests are about.
private struct Bytes: Hashable {
    let raw: [UInt8]
    init(_ path: String) { raw = Array(path.utf8) }
    var path: String { String(decoding: raw, as: UTF8.self) }
}

private actor ByteCloud: CloudNotesAPI {
    struct Row { var source: String?; var version: Int; var seq: Int }
    private var rows: [Bytes: Row] = [:]
    private var seq = 0
    private(set) var pushed: [CloudWrite] = []

    /// Another device's write.
    func put(_ path: String, _ source: String?) {
        seq += 1
        rows[Bytes(path)] = Row(source: source, version: (rows[Bytes(path)]?.version ?? 0) + 1, seq: seq)
    }

    /// The feed is unreachable past `seq`, one change a page.
    private var failsFrom: Int?
    func fail(from seq: Int?) { failsFrom = seq }

    func text(_ path: String) -> String? { rows[Bytes(path)]?.source }
    var live: Int { rows.values.filter { $0.source != nil }.count }
    func forgetPushed() { pushed = [] }

    func changes(since: Int, limit: Int) async throws -> CloudChangePage {
        if let failsFrom, since >= failsFrom { throw URLError(.networkConnectionLost) }
        let after = rows.filter { $0.value.seq > since }.sorted { $0.value.seq < $1.value.seq }
        let page = after.prefix(failsFrom == nil ? limit : 1)
        return CloudChangePage(
            changes: page.map { CloudChange(path: $0.key.path, source: $0.value.source, version: $0.value.version, seq: $0.value.seq, author: nil) },
            cursor: page.last?.value.seq ?? since, more: page.count < after.count || failsFrom != nil)
    }

    func push(_ writes: [CloudWrite], confirmDeletions: Bool) async throws -> CloudPushResult {
        CloudPushResult(results: writes.map { write in
            pushed.append(write)
            let row = rows[Bytes(write.path)], current = row?.version ?? 0
            guard current == write.baseVersion || (row?.source == nil && write.baseVersion == 0) else {
                return .conflict(version: current, source: row?.source)
            }
            put(write.path, write.source)
            return .ok(version: current + 1)
        }, paused: nil)
    }
}

/// An accented name has two spellings in Unicode. They are one file on a Mac
/// or an iPhone and two notes in Kore Cloud, where older apps sent both
/// (2026-12-21). One note, one spelling, and nothing the second copy does
/// may take the note away or write over it.
final class SpellingTwinTests: XCTestCase {
    private let note = "Books/Longevit\u{00E0}.md", twin = "Books/Longevita\u{0300}.md"
    private var temp: URL!
    private var vault: Vault { Vault(root: temp.appendingPathComponent("vault", isDirectory: true)) }
    private var stateFolder: URL { temp.appendingPathComponent("state", isDirectory: true) }

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("spelling-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp.appendingPathComponent("vault/Books"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: temp) }

    private func engine(_ cloud: ByteCloud) -> CloudSyncEngine {
        CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: stateFolder))
    }

    private func write(_ text: String) throws { try text.write(to: vault.url(for: note), atomically: true, encoding: .utf8) }
    private var here: String? { try? String(contentsOf: vault.url(for: note), encoding: .utf8) }

    /// This device and Kore Cloud agree on `note`.
    private func paired(_ cloud: ByteCloud, _ text: String = "one\n") async throws -> CloudSyncEngine {
        await cloud.put(note, text)
        let sync = engine(cloud)
        _ = try await sync.sync()
        return sync
    }

    /// The record an older app left: it knows the twin's version, not the
    /// note's, and the feed's place is past every change so far.
    private func leaveOldRecord(version: Int, twinText: String) throws {
        try CloudSyncState(folder: stateFolder).rememberTwin(twin, twinText)
        let file = stateFolder.appendingPathComponent("index.json")
        let index: [String: Any] = ["cursor": 1000, "notes": [note: ["version": version, "modifiedMs": 0]]]
        try JSONSerialization.data(withJSONObject: index).write(to: file)
    }

    func testListedFilesHaveOneSpelling() throws {
        try "x".write(toFile: vault.root.path + "/" + twin, atomically: true, encoding: .utf8)
        try "x".write(toFile: vault.root.path + "/Books/cafe\u{0301}.pdf", atomically: true, encoding: .utf8)
        XCTAssertEqual(vault.markdownPaths().map { Array($0.path.utf8) }, [Array(note.utf8)])
        XCTAssertEqual(vault.files().map { Array($0.path.utf8) }, [Array("Books/caf\u{00E9}.pdf".utf8)])
    }

    /// The file system names the edited file in the other spelling.
    func testAnEditGoesToTheNoteAndMakesNoTwin() async throws {
        let cloud = ByteCloud(), sync = try await paired(cloud)
        try write("one\ntwo\n")
        await sync.localChanged([twin])
        _ = try await sync.flush()
        let (live, text) = (await cloud.live, await cloud.text(note))
        XCTAssertEqual(live, 1)
        XCTAssertEqual(text, "one\ntwo\n")
    }

    func testDeletingTheTwinKeepsTheNote() async throws {
        let cloud = ByteCloud(), sync = try await paired(cloud)
        await cloud.put(twin, "one\n")
        _ = try await sync.sync()
        for _ in 0..<3 { await cloud.put(twin, "one\n") }
        await cloud.put(twin, nil)
        _ = try await sync.sync()
        XCTAssertEqual(here, "one\n")
        let text = await cloud.text(note)
        XCTAssertEqual(text, "one\n")
    }

    /// An older app elsewhere still edits the twin: its writing reaches the note, once.
    func testAnEditToTheTwinJoinsTheNote() async throws {
        let cloud = ByteCloud(), sync = try await paired(cloud, "one\ntwo\n")
        await cloud.put(twin, "one\ntwo\nfrom the old app\n")
        try write("mine\none\ntwo\n")
        _ = try await sync.sync()
        XCTAssertEqual(here, "mine\none\ntwo\nfrom the old app\n")
        await cloud.put(twin, "one\ntwo\nfrom the old app\nagain\n")
        _ = try await sync.sync()
        XCTAssertEqual(here, "mine\none\ntwo\nfrom the old app\nagain\n")
        let (text, copy) = (await cloud.text(note), await cloud.text(twin))
        XCTAssertEqual(text, here)
        XCTAssertEqual(copy, "one\ntwo\nfrom the old app\nagain\n", "nothing is sent to the twin")
    }

    /// The twin's versions run ahead of the note's: another device's edit to the note still lands.
    func testAnEditToTheNoteLandsWhileTheTwinIsAhead() async throws {
        let cloud = ByteCloud(), sync = try await paired(cloud)
        for _ in 0..<4 { await cloud.put(twin, "one\n") }
        _ = try await sync.sync()
        await cloud.put(note, "one\nfrom the Mac\n")
        _ = try await sync.sync()
        XCTAssertEqual(here, "one\nfrom the Mac\n")
    }

    /// An older app skipped an edit to the note, taking the twin's version for
    /// the note's. The first sync finds it, though the feed is past it.
    func testAnEditAnOlderAppSkippedIsFound() async throws {
        let cloud = ByteCloud()
        _ = try await paired(cloud)
        for _ in 0..<2 { await cloud.put(twin, "one\nhere\n") }
        await cloud.put(note, "from the Mac\none\n") // version 2, as the twin's
        try write("one\nhere\n")
        try leaveOldRecord(version: 2, twinText: "one\nhere\n")
        let sync = engine(cloud)
        _ = try await sync.sync()
        XCTAssertEqual(here, "from the Mac\none\nhere\n")
        let text = await cloud.text(note)
        XCTAssertEqual(text, here)
        await cloud.forgetPushed()
        _ = try await sync.sync()
        let again = await cloud.pushed
        XCTAssertTrue(again.isEmpty, "settled once, not on every sync")
    }

    /// A deletion decided on an old record could be aimed at the wrong version: the note comes back.
    func testADeletionOnAnOldRecordNeverTakesAnUnseenEdit() async throws {
        let cloud = ByteCloud()
        _ = try await paired(cloud)
        await cloud.put(note, "one\nunseen\n")
        try leaveOldRecord(version: 2, twinText: "one\n")
        try FileManager.default.removeItem(at: vault.url(for: note))
        _ = try await engine(cloud).sync()
        let text = await cloud.text(note)
        XCTAssertEqual(text, "one\nunseen\n")
        XCTAssertEqual(here, "one\nunseen\n")
    }

    /// A new device takes the note, and leaves an outdated twin where it is.
    func testANewDeviceTakesTheNoteNotTheTwin() async throws {
        let cloud = ByteCloud()
        await cloud.put(twin, "old\n")
        await cloud.put(note, "new\n")
        _ = try await engine(cloud).sync()
        XCTAssertEqual(here, "new\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.url(for: ".trash").path))
        let copy = await cloud.text(twin)
        XCTAssertEqual(copy, "old\n")
    }

    /// A note Kore Cloud only holds under the other spelling still arrives, and gets its own row.
    func testANoteThatIsOnlyATwinArrives() async throws {
        let cloud = ByteCloud()
        await cloud.put(twin, "only here\n")
        _ = try await engine(cloud).sync()
        XCTAssertEqual(here, "only here\n")
        let text = await cloud.text(note)
        XCTAssertEqual(text, "only here\n")
    }

    func testADeletedNoteIsNotBroughtBackByItsTwin() async throws {
        let cloud = ByteCloud()
        await cloud.put(note, "one\n")
        await cloud.put(twin, "one\n")
        await cloud.put(note, nil)
        _ = try await engine(cloud).sync()
        XCTAssertNil(here)
    }

    /// Made private, a note leaves Kore Cloud with its twin; what an older app wrote in the twin stays here.
    func testAPrivateNoteLeavesKoreCloudWithItsTwin() async throws {
        let cloud = ByteCloud(), sync = try await paired(cloud)
        await cloud.put(twin, "one\n")
        _ = try await sync.sync()
        try write("---\nprivate: true\n---\none\nsecret\n")
        await cloud.put(twin, "one\nfrom the old app\n")
        for _ in 0..<2 { _ = try await sync.sync() }
        let (live, sent) = (await cloud.live, await cloud.pushed)
        XCTAssertEqual(live, 0)
        XCTAssertFalse(sent.contains { $0.source?.contains("secret") == true })
        let text = try XCTUnwrap(here)
        XCTAssertTrue(NoteText.isPrivate(text))
        for line in ["one", "secret", "from the old app"] { XCTAssertEqual(text.components(separatedBy: line).count, 2, line) }
    }

    /// Renamed as it was made private: the copy at its old name goes as well.
    func testAPrivateNoteRenamedLeavesKoreCloudWithItsTwin() async throws {
        let cloud = ByteCloud(), text = "The train leaves at nine\n", sync = try await paired(cloud, text)
        await cloud.put(twin, text)
        _ = try await sync.sync()
        try FileManager.default.removeItem(at: vault.url(for: note))
        try ("---\nprivate: true\n---\n" + text).write(to: vault.url(for: "Trip.md"), atomically: true, encoding: .utf8)
        _ = try await sync.sync()
        let live = await cloud.live
        XCTAssertEqual(live, 0)
    }

    /// A private note this device never shared has nothing to do with a copy of the same name.
    func testAPrivateNoteNeverSharedLeavesTheTwinAlone() async throws {
        let cloud = ByteCloud()
        await cloud.put("other.md", "x\n")
        let sync = engine(cloud)
        _ = try await sync.sync()
        let secret = "---\nprivate: true\n---\nsecret\n"
        try write(secret)
        await cloud.put(twin, "one\n")
        for _ in 0..<2 { _ = try await sync.sync() }
        XCTAssertEqual(here, secret)
        let (copy, sent) = (await cloud.text(twin), await cloud.pushed)
        XCTAssertEqual(copy, "one\n")
        XCTAssertTrue(sent.isEmpty)
    }

    /// An older app only knew the note under the other spelling: made private
    /// before the first sync of this version, it still leaves Kore Cloud.
    func testAPrivateNoteOnAnOldRecordLeavesKoreCloud() async throws {
        let cloud = ByteCloud()
        await cloud.put(note, "one\n")
        await cloud.put(twin, "one\n")
        try leaveOldRecord(version: 1, twinText: "one\n")
        try write("---\nprivate: true\n---\none\n")
        _ = try await engine(cloud).sync()
        let live = await cloud.live
        XCTAssertEqual(live, 0)
        XCTAssertEqual(here?.components(separatedBy: "one").count, 2, "its text is not doubled")
    }

    /// The first device to update made the note's own row; this one updates with an unsent edit.
    func testAnOldRecordDoesNotDoubleTheNote() async throws {
        let cloud = ByteCloud()
        await cloud.put(note, "# Title\n\none\ntwo\n")
        await cloud.put(twin, "# Title\n\none\ntwo\n")
        try leaveOldRecord(version: 1, twinText: "# Title\n\none\ntwo\n")
        try write("# Title\n\none\ntwo\nunsent\n")
        _ = try await engine(cloud).sync()
        XCTAssertEqual(here, "# Title\n\none\ntwo\nunsent\n")
        let text = await cloud.text(note)
        XCTAssertEqual(text, here)
    }

    /// The first pull stops after the deletion was read: the twin still brings nothing back.
    func testAnInterruptedPullDoesNotBringADeletedNoteBack() async throws {
        let cloud = ByteCloud()
        await cloud.put(twin, "one\n")
        await cloud.put(note, "one\n")
        await cloud.put(note, nil)
        await cloud.fail(from: 3)
        do { _ = try await engine(cloud).sync(); XCTFail("the pull stops") } catch {}
        await cloud.fail(from: nil)
        _ = try await engine(cloud).sync()
        XCTAssertNil(here)
        let live = await cloud.live
        XCTAssertEqual(live, 1, "only the twin, as it was")
    }

    /// Two devices, an agent and an app that isn't updated yet write to one
    /// note in any order: no line is ever lost, and no device sends the twin
    /// anything.
    func testNoOrderOfWritesLosesALine() async throws {
        for seed in UInt64(1)...40 {
            var dice = Dice(seed: seed), wrote = 0
            let cloud = ByteCloud()
            await cloud.put(note, "start\n")
            var devices: [(file: URL, sync: CloudSyncEngine)] = []
            for name in ["mac", "phone"] {
                let home = temp.appendingPathComponent("\(name)-\(seed)"), vault = Vault(root: home.appendingPathComponent("vault"))
                try FileManager.default.createDirectory(at: vault.root.appendingPathComponent("Books"), withIntermediateDirectories: true)
                devices.append((vault.url(for: note), CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: home.appendingPathComponent("state")))))
                _ = try await devices.last!.sync.sync()
            }
            func line() -> String { wrote += 1; return "line \(wrote)\n" }
            for _ in 0..<14 {
                let device = devices[dice.roll(2)]
                let (inNote, inTwin) = (await cloud.text(note), await cloud.text(twin))
                switch dice.roll(6) {
                case 0, 1:
                    try (String(contentsOf: device.file, encoding: .utf8) + line()).write(to: device.file, atomically: true, encoding: .utf8)
                    await device.sync.localChanged([dice.roll(2) == 0 ? note : twin])
                case 2: _ = try await device.sync.flush()
                case 3: _ = try await device.sync.sync()
                case 4: await cloud.put(note, line() + (inNote ?? ""))
                default: await cloud.put(twin, (inTwin ?? inNote ?? "") + line())
                }
            }
            for _ in 0..<3 { for device in devices { _ = try await device.sync.sync() } }
            let expected = Set(["start"] + (0..<wrote).map { "line \($0 + 1)" })
            let (text, sent) = (await cloud.text(note), await cloud.pushed)
            for copy in [text] + devices.map({ try? String(contentsOf: $0.file, encoding: .utf8) }) {
                XCTAssertEqual(Set((copy ?? "").split(separator: "\n").map(String.init)), expected, "seed \(seed)")
            }
            XCTAssertTrue(sent.allSatisfy { VaultPath.isCanonical($0.path) && $0.source != nil }, "seed \(seed)")
        }
    }

    func testUnionKeepsEveryLineOnce() {
        XCTAssertEqual(NoteMerge.union(ours: "a\nb\nmine\nc\n", theirs: "a\ntheirs\nb\nc\n", newer: .ours), "a\ntheirs\nb\nmine\nc\n")
    }

    /// On the real file system: a file stored in the other spelling, listed
    /// by the system, then edited.
    func testAFileStoredInTheOtherSpellingMakesNoTwin() async throws {
        try "x".write(to: vault.url(for: note), atomically: true, encoding: .utf8)
        try XCTSkipUnless(FileManager.default.fileExists(atPath: vault.root.path + "/" + twin), "this file system takes the two spellings for two files")
        try FileManager.default.removeItem(at: vault.url(for: note))
        let cloud = ByteCloud(), sync = try await paired(cloud)
        try FileManager.default.removeItem(at: vault.url(for: note))
        try "one\ntwo\n".write(toFile: vault.root.path + "/" + twin, atomically: true, encoding: .utf8)
        _ = try await sync.sync()
        let (live, text) = (await cloud.live, await cloud.text(note))
        XCTAssertEqual(live, 1)
        XCTAssertEqual(text, "one\ntwo\n")
    }
}

private actor ByteFileCloud: CloudFileAPI {
    struct Row { var hash: String?; var size: Int; var version: Int; var seq: Int }
    private var rows: [Bytes: Row] = [:]
    private var blobs: [String: Data] = [:]
    private var seq = 0

    /// Another device's write.
    func put(_ path: String, _ text: String?) {
        let bytes = text.map { Data($0.utf8) }, hash = bytes.map(CloudFileRules.hash)
        if let bytes, let hash { blobs[hash] = bytes }
        write(path, hash, bytes?.count ?? 0)
    }

    private func write(_ path: String, _ hash: String?, _ size: Int) {
        seq += 1
        rows[Bytes(path)] = Row(hash: hash, size: size, version: (rows[Bytes(path)]?.version ?? 0) + 1, seq: seq)
    }

    func text(_ path: String) -> String? { rows[Bytes(path)]?.hash.flatMap { blobs[$0] }.map { String(decoding: $0, as: UTF8.self) } }
    var live: Int { rows.values.filter { $0.hash != nil }.count }

    func fileChanges(since: Int, limit: Int) async throws -> CloudFileChangePage? {
        let after = rows.filter { $0.value.seq > since }.sorted { $0.value.seq < $1.value.seq }
        return CloudFileChangePage(
            changes: after.map { CloudFileChange(path: $0.key.path, hash: $0.value.hash, size: $0.value.size, version: $0.value.version, movedTo: nil) },
            cursor: seq, more: false)
    }

    func pushFiles(_ writes: [CloudFileWrite], confirmDeletions: Bool) async throws -> CloudFilePushResult {
        CloudFilePushResult(results: writes.map { sent in
            let row = rows[Bytes(sent.path)], current = row?.version ?? 0
            guard current == sent.baseVersion || (row?.hash == nil && sent.baseVersion == 0) else {
                return .conflict(version: current, hash: row?.hash, size: row?.size ?? 0)
            }
            write(sent.path, sent.hash, sent.size)
            return .ok(version: current + 1)
        }, paused: nil)
    }

    func uploadBlob(_ hash: String, _ bytes: Data) async throws { blobs[hash] = bytes }
    func downloadBlob(_ hash: String) async throws -> Data { try XCTUnwrap(blobs[hash]) }
}

/// The same for attachments, whose bytes can't be merged: a second copy that
/// differs is kept beside the file.
final class SpellingTwinFileTests: XCTestCase {
    private let file = "Caf\u{00E9}.pdf", twin = "Cafe\u{0301}.pdf", beside = "Caf\u{00E9} (conflict).pdf"
    private var temp: URL!
    private var vault: Vault { Vault(root: temp.appendingPathComponent("vault", isDirectory: true)) }
    private var record: URL { temp.appendingPathComponent("files.json") }

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("spelling-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp.appendingPathComponent("vault"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: temp) }

    private func engine(_ cloud: ByteFileCloud) -> CloudFileSyncEngine {
        CloudFileSyncEngine(cloud: cloud, vault: vault, state: CloudFileState(file: record))
    }

    private func here(_ path: String) -> String? { try? String(contentsOf: vault.url(for: path), encoding: .utf8) }

    private func paired(_ cloud: ByteFileCloud) async throws -> CloudFileSyncEngine {
        await cloud.put(file, "one")
        let sync = engine(cloud)
        _ = try await sync.sync()
        return sync
    }

    func testAnEditGoesToTheFileAndMakesNoTwin() async throws {
        let cloud = ByteFileCloud(), sync = try await paired(cloud)
        try "two".write(to: vault.url(for: file), atomically: true, encoding: .utf8)
        await sync.localChanged([twin])
        _ = try await sync.flush()
        let (live, text) = (await cloud.live, await cloud.text(file))
        XCTAssertEqual(live, 1)
        XCTAssertEqual(text, "two")
    }

    func testDeletingTheTwinKeepsTheFile() async throws {
        let cloud = ByteFileCloud(), sync = try await paired(cloud)
        await cloud.put(twin, "one")
        _ = try await sync.sync()
        await cloud.put(twin, nil)
        _ = try await sync.sync()
        XCTAssertEqual(here(file), "one")
        let text = await cloud.text(file)
        XCTAssertEqual(text, "one")
    }

    func testATwinThatDiffersIsKeptBesideTheFile() async throws {
        let cloud = ByteFileCloud(), sync = try await paired(cloud)
        await cloud.put(twin, "from the old app")
        for _ in 0..<2 { _ = try await sync.sync() }
        XCTAssertEqual(here(file), "one")
        XCTAssertEqual(here(beside), "from the old app")
        let text = await cloud.text(file)
        XCTAssertEqual(text, "one")
    }

    func testAFileThatIsOnlyATwinArrives() async throws {
        let cloud = ByteFileCloud()
        await cloud.put(twin, "only here")
        _ = try await engine(cloud).sync()
        XCTAssertEqual(here(file), "only here")
        let text = await cloud.text(file)
        XCTAssertEqual(text, "only here")
    }

    func testADeletedFileIsNotBroughtBackByItsTwin() async throws {
        let cloud = ByteFileCloud()
        for path in [file, twin] { await cloud.put(path, "one") }
        await cloud.put(file, nil)
        _ = try await engine(cloud).sync()
        XCTAssertNil(here(file))
    }

    /// An older app's record holds the twin's version for the file's own: a
    /// deletion decided on it takes no bytes this device never had.
    func testADeletionOnAnOldRecordNeverTakesUnseenBytes() async throws {
        let cloud = ByteFileCloud()
        _ = try await paired(cloud)
        await cloud.put(file, "unseen")
        var index = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: record)) as? [String: Any])
        index["oneSpelling"] = nil
        index["cursor"] = 1000
        var files = try XCTUnwrap(index["files"] as? [String: [String: Any]])
        files[file]?["version"] = 2
        index["files"] = files
        try JSONSerialization.data(withJSONObject: index).write(to: record)
        try FileManager.default.removeItem(at: vault.url(for: file))
        _ = try await engine(cloud).sync()
        XCTAssertEqual(here(file), "unseen")
        let text = await cloud.text(file)
        XCTAssertEqual(text, "unseen")
    }
}
