import XCTest
@testable import Kore_Native

/// Several devices on one Kore Cloud, doing what people do in a random order:
/// write, take lines out, rename, move, delete, make private, lose the
/// network, run out of disk, be closed halfway. Whatever the order:
///
/// - a line someone wrote and nobody took out is still in a note;
/// - what was written in a private note never reaches Kore Cloud;
/// - once everything has synced, every device holds the same notes. On a
///   Mac's disk one file stands for notes that say the same and whose names
///   differ only by capitals.
///
/// Each line carries a word of its own, so a lost line is a missing word.
/// `KORE_SYNC_FUZZ_SEQUENCES` runs more, from `KORE_SYNC_FUZZ_FROM` on;
/// `KORE_SYNC_FUZZ_SEED` runs just one.
final class SyncFuzzTests: XCTestCase {
    func testNoOrderOfThingsLosesALine() async throws {
        let environment = ProcessInfo.processInfo.environment
        if let seed = environment["KORE_SYNC_FUZZ_SEED"].flatMap(UInt64.init) {
            for fault in try await SyncFuzzRun(seed: seed).play() { XCTFail(fault) }
            return
        }
        let sequences = environment["KORE_SYNC_FUZZ_SEQUENCES"].flatMap(Int.init) ?? 300
        let first = environment["KORE_SYNC_FUZZ_FROM"].flatMap(UInt64.init) ?? 1
        try await play(first..<(first + UInt64(sequences)))
    }

    /// Seeds that once lost a line or left a note on one device. They play
    /// other sequences once the steps below change: LostAnswerTests keeps
    /// what they found, step by step.
    func testTheSequencesThatOnceFailed() async throws { try await play([8377, 1932]) }

    private func play(_ seeds: some Sequence<UInt64>) async throws {
        for seed in seeds {
            for fault in try await SyncFuzzRun(seed: seed).play() { XCTFail("seed \(seed): \(fault)") }
        }
    }
}

/// One device: its own vault, its own sync record.
private final class FuzzDevice: @unchecked Sendable {
    let name: String
    let vault: Vault
    let record: URL
    let cloud: FuzzCloud
    var engine: CloudSyncEngine
    /// Words written in a note that was private at the time.
    var secrets = Set<String>()

    init(name: String, in folder: URL, cloud: FuzzCloud) throws {
        self.name = name
        self.cloud = cloud
        vault = Vault(root: folder.appendingPathComponent("\(name)/vault", isDirectory: true))
        record = folder.appendingPathComponent("\(name)/record", isDirectory: true)
        try FileManager.default.createDirectory(at: vault.root, withIntermediateDirectories: true)
        engine = CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: record))
    }

    /// The record as it is on disk now, for `reopenWithKeptRecord`.
    private var kept: Data?
    private var index: URL { record.appendingPathComponent("index.json") }

    func keepRecordOnDisk() { kept = try? Data(contentsOf: index) }

    func reopenWithKeptRecord() throws {
        if let kept { try kept.write(to: index) } else { try? FileManager.default.removeItem(at: index) }
        reopen()
    }

    func reopen() { engine = CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: record)) }

    var paths: [String] { vault.markdownPaths().map(\.path).sorted() }

    var notes: [String: String] { paths.reduce(into: [:]) { $0[$1] = try? vault.read($1) } }

    /// The folders of the vault take no writes: a full disk.
    func setFull(_ full: Bool) {
        let walker = FileManager.default.enumerator(at: vault.root, includingPropertiesForKeys: [.isDirectoryKey])
        var folders = [vault.root]
        while let url = walker?.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { folders.append(url) }
        }
        for folder in folders { try? FileManager.default.setAttributes([.posixPermissions: full ? 0o555 : 0o755], ofItemAtPath: folder.path) }
    }
}

private final class SyncFuzzRun: @unchecked Sendable {
    private let names: [String]
    private static let folders = ["", "Work/", "Work/Old/"]

    private var dice: Dice
    private let folder: URL
    private let capitals: CapitalsOnDisk
    private let cloud = FuzzCloud()
    private var devices: [FuzzDevice] = []
    private var written = 0
    /// Words someone wrote and nobody took out.
    private var owed = Set<String>()
    private var takenOut = Set<String>()
    /// The devices that deleted a note holding a word.
    private var deleters: [String: Set<String>] = [:]
    private(set) var story: [String] = []

    init(seed: UInt64) throws {
        dice = Dice(seed: seed)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("sync-fuzz-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        capitals = try CapitalsOnDisk.of(folder)
        names = ["Alpha", capitals == .neither ? "Beta" : "alpha", "Citt\u{00E0}", "Today", "Plan", "Log"]
        for name in ["mac", "phone", "pad"].prefix(2 + dice.roll(2)) {
            devices.append(try FuzzDevice(name: name, in: folder, cloud: cloud))
        }
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Plays the sequence and says what went wrong, with the steps before it.
    func play() async throws -> [String] {
        for device in devices { _ = try await device.engine.sync() }
        for _ in 0..<(8 + dice.roll(30)) {
            let device = dice.pick(devices)
            if dice.roll(3) == 0 { try await sync(device) } else { edit(device) }
        }
        try await settle()
        let faults = await verdict()
        return faults.isEmpty ? [] : faults + ["steps:\n" + story.joined(separator: "\n")]
    }

    // MARK: What a person does

    private func edit(_ device: FuzzDevice) {
        let paths = device.paths
        guard !paths.isEmpty, dice.roll(6) > 0 else { return create(device) }
        let path = dice.pick(paths)
        guard let text = try? device.vault.read(path) else { return }
        switch dice.roll(12) {
        case 0...4: write(device, path, over: text)
        case 5, 6: takeOut(device, path, from: text)
        case 7, 8: rename(device, path)
        case 9: delete(device, path, text)
        case 10: setPrivate(device, path, text)
        default: restore(device)
        }
    }

    private func word() -> String { written += 1; return "w\(written)." }

    private static func words(_ text: String) -> Set<String> {
        Set(text.split(whereSeparator: \.isWhitespace).map(String.init).filter { $0.hasPrefix("w") && $0.hasSuffix(".") })
    }

    private func note(_ word: String, by device: FuzzDevice, in text: String) {
        owed.insert(word)
        if NoteText.isPrivate(text) { device.secrets.insert(word) }
    }

    private func create(_ device: FuzzDevice) {
        let path = dice.pick(Self.folders) + dice.pick(names) + ".md"
        guard !device.paths.contains(path) else { return }
        let word = word()
        do { try device.vault.append("# Note\n\nborn \(word)", to: path) } catch { return }
        note(word, by: device, in: "")
        story.append("\(device.name) creates \(path) with \(word)")
    }

    private func write(_ device: FuzzDevice, _ path: String, over text: String) {
        var lines = text.components(separatedBy: "\n")
        let word = word()
        let header = NoteMerge.splitHeader(text).0.components(separatedBy: "\n").count - 1
        lines.insert("line \(word)", at: header + dice.roll(lines.count - header))
        save(device, path, lines.joined(separator: "\n"), over: text)
        note(word, by: device, in: text)
        story.append("\(device.name) writes \(word) in \(path)")
    }

    private func takeOut(_ device: FuzzDevice, _ path: String, from text: String) {
        var lines = text.components(separatedBy: "\n")
        let marked = lines.indices.filter { !Self.words(lines[$0]).isEmpty }
        guard !marked.isEmpty else { return }
        let gone = lines.remove(at: dice.pick(marked))
        save(device, path, lines.joined(separator: "\n"), over: text)
        owed.subtract(Self.words(gone))
        takenOut.formUnion(Self.words(gone))
        story.append("\(device.name) takes \(Self.words(gone).sorted()) out of \(path)")
    }

    private func save(_ device: FuzzDevice, _ path: String, _ text: String, over base: String) {
        _ = try? device.vault.saveEdit(text, to: path, base: base)
    }

    private func rename(_ device: FuzzDevice, _ path: String) {
        let next = dice.pick(Self.folders) + dice.pick(names) + ".md"
        let from = device.vault.url(for: path), to = device.vault.url(for: next)
        // On a Mac's disk a name with other capitals is there already: the note itself.
        let isItself = capitals == .oneFile && next.lowercased() == path.lowercased()
        guard next != path, isItself || !FileManager.default.fileExists(atPath: to.path) else { return }
        try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard renameOnDisk(from, to) else { return }
        story.append("\(device.name) moves \(path) to \(next)")
    }

    private func delete(_ device: FuzzDevice, _ path: String, _ text: String) {
        guard (try? device.vault.trash(path)) != nil else { return }
        owed.subtract(Self.words(text))
        for word in Self.words(text) { deleters[word, default: []].insert(device.name) }
        story.append("\(device.name) deletes \(path)")
    }

    private func setPrivate(_ device: FuzzDevice, _ path: String, _ text: String) {
        guard !NoteText.isPrivate(text) else { return }
        save(device, path, "---\nprivate: true\n---\n" + text, over: text)
        story.append("\(device.name) makes \(path) private")
    }

    private func restore(_ device: FuzzDevice) {
        let trash = device.vault.url(for: ".trash")
        guard let kept = try? FileManager.default.contentsOfDirectory(atPath: trash.path).sorted(), !kept.isEmpty else { return }
        let name = dice.pick(kept), path = name
        guard !FileManager.default.fileExists(atPath: device.vault.url(for: path).path),
              (try? device.vault.restore(".trash/" + name, to: path)) != nil,
              let text = try? device.vault.read(path) else { return }
        // A copy put back unchanged gives way to another device's own deletion.
        owed.formUnion(Self.words(text).subtracting(takenOut).filter { deleters[$0, default: []].isSubset(of: [device.name]) })
        story.append("\(device.name) restores \(path)")
    }

    // MARK: Sync, and what happens to it

    private func sync(_ device: FuzzDevice) async throws {
        device.keepRecordOnDisk()
        let kind = dice.roll(10)
        let fault: (inCalls: Int, FuzzCloud.Fault)? = switch kind {
        case 0: (dice.roll(3), .lost)
        case 1, 2: (dice.roll(3), .answerLost)
        default: nil
        }
        let typing = dice.roll(3) == 0
        let isFull = kind == 3
        await cloud.arrange(meanwhile: { [self] in
            if typing { edit(device) }
            if isFull { device.setFull(true) }
        }, fault: fault, onEveryCall: { device.keepRecordOnDisk() })
        story.append("\(device.name) syncs" + (typing ? ", typing meanwhile" : "") + (isFull ? ", disk full" : "") + (fault.map { ", \($0)" } ?? ""))
        do { _ = try await device.engine.sync(background: kind == 4) } catch { story.append("  stopped: \(error)") }
        if isFull { device.setFull(false) }
        await cloud.arrange(meanwhile: nil, fault: nil)
        if kind == 5 || kind == 2 {
            // Closed before the record was written: the notes and the agreed
            // texts are the new ones, the record the one its last call left.
            try device.reopenWithKeptRecord()
            story.append("  \(device.name) was closed before it wrote its record")
        } else if kind == 6 {
            device.reopen()
        }
    }

    /// Everyone online with nothing else going on, a few times around.
    private func settle() async throws {
        story.append("everyone syncs")
        for _ in 0..<4 {
            for device in devices where try await device.engine.sync() != nil {
                _ = try await device.engine.sync(confirmDeletions: true)
            }
        }
    }

    private func verdict() async -> [String] {
        var faults: [String] = []
        let shared = await cloud.notes
        var found = Set<String>(), hidden = Set<String>()
        for device in devices {
            for (path, text) in device.notes {
                found.formUnion(Self.words(text))
                if NoteText.isPrivate(text) { hidden.insert(path) }
            }
        }
        let lost = owed.subtracting(found)
        if !lost.isEmpty { faults.append("lost \(lost.sorted())") }
        let name = { [capitals] (path: String) in capitals == .oneFile ? path.lowercased() : path }
        let secret = Set(hidden.map(name))
        /// What each name says: one text, unless notes of one name disagree.
        func texts(_ notes: [String: String]) -> [String: Set<String>] {
            Dictionary(notes.map { (name($0.key), [$0.value]) }, uniquingKeysWith: { $0.union($1) }).filter { !secret.contains($0.key) }
        }
        for device in devices where texts(device.notes) != texts(shared) {
            faults.append("\(device.name) holds \(device.notes), Kore Cloud \(shared), private \(hidden.sorted())")
        }
        let secrets = devices.reduce(into: Set<String>()) { $0.formUnion($1.secrets) }
        let leaked = await cloud.received.reduce(into: Set<String>()) { $0.formUnion(Self.words($1)) }.intersection(secrets)
        if !leaked.isEmpty { faults.append("private words went up: \(leaked.sorted())") }
        return faults
    }
}
