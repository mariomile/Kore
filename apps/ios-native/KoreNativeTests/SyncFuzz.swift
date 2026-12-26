import XCTest
@testable import Kore_Native

/// The same throws for the same seed.
struct Dice {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }

    mutating func roll(_ sides: Int) -> Int {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return Int(state % UInt64(sides))
    }

    mutating func pick<Element>(_ list: [Element]) -> Element { list[roll(list.count)] }
}

/// How the disk under the tests takes two names that differ only by capitals.
enum CapitalsOnDisk {
    /// Two files: an iPhone, Linux.
    case twoFiles
    /// One file, found under either name: a Mac.
    case oneFile
    /// The iPhone simulator on a Mac: looked up as two, kept as one. No device does this.
    case neither

    static func of(_ folder: URL) throws -> CapitalsOnDisk {
        let probe = folder.appendingPathComponent("capitals-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: probe, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: probe) }
        try "a".write(to: probe.appendingPathComponent("name"), atomically: true, encoding: .utf8)
        let other = probe.appendingPathComponent("Name")
        if FileManager.default.fileExists(atPath: other.path) { return .oneFile }
        try? "b".write(to: other, atomically: true, encoding: .utf8)
        return try FileManager.default.contentsOfDirectory(atPath: probe.path).count == 1 ? .neither : .twoFiles
    }
}

/// A Kore Cloud in memory that answers as the Worker does (apps/cloud/src:
/// sync.ts `applyPush`, store.ts `writeMany`): paths compared byte by byte,
/// compare-and-swap writes, a deletion of a note already gone accepted,
/// moves paired inside one push, the hour's deletions counted and then held.
actor FuzzCloud: CloudNotesAPI {
    private struct Bytes: Hashable {
        let raw: [UInt8]
        init(_ path: String) { raw = Array(path.utf8) }
        var path: String { String(decoding: raw, as: UTF8.self) }
    }
    private struct Row { var source: String?; var version: Int; var seq: Int; var movedTo: String? }

    /// What goes wrong with one call.
    enum Fault: Sendable {
        /// The call never arrives.
        case lost
        /// It arrives and is done; the answer never comes back.
        case answerLost
    }

    private var rows: [Bytes: Row] = [:]
    private var seq = 0
    private var losses = 0
    private var holding = false
    /// Every text a device ever sent up.
    private(set) var received: [String] = []
    /// Runs while a call is on its way: another hand at the same time.
    private var meanwhile: (@Sendable () -> Void)?
    private var fault: (inCalls: Int, Fault)?
    /// Runs at every call: what the device has on disk as it asks.
    private var onEveryCall: (@Sendable () -> Void)?

    func arrange(meanwhile: (@Sendable () -> Void)?, fault: (inCalls: Int, Fault)?, onEveryCall: (@Sendable () -> Void)? = nil) {
        self.onEveryCall = onEveryCall
        self.meanwhile = meanwhile
        self.fault = fault
    }

    var notes: [String: String] {
        rows.reduce(into: [:]) { if let source = $1.value.source { $0[$1.key.path] = source } }
    }

    private func arrive() throws -> Fault? {
        onEveryCall?()
        meanwhile?()
        meanwhile = nil
        guard let (calls, fault) = fault else { return nil }
        guard calls == 0 else { self.fault = (calls - 1, fault); return nil }
        self.fault = nil
        if case .lost = fault { throw URLError(.networkConnectionLost) }
        return fault
    }

    func changes(since: Int, limit: Int) async throws -> CloudChangePage {
        let lost = try arrive()
        let page = rows.filter { $0.value.seq > since }.sorted { $0.value.seq < $1.value.seq }.prefix(limit)
        if lost != nil { throw URLError(.networkConnectionLost) }
        return CloudChangePage(
            changes: page.map { CloudChange(path: $0.key.path, source: $0.value.source, version: $0.value.version, seq: $0.value.seq, author: nil, movedTo: $0.value.movedTo) },
            cursor: page.last?.value.seq ?? since, more: page.count == limit)
    }

    func push(_ writes: [CloudWrite], confirmDeletions: Bool) async throws -> CloudPushResult {
        let lost = try arrive()
        received += writes.compactMap(\.source)
        let moves = CloudMoves.pair(
            deleted: writes.filter { $0.source == nil }.map(\.path),
            created: writes.filter { $0.source != nil && $0.baseVersion == 0 }.map(\.path))
        let losing = writes.filter { $0.source == nil && moves[$0.path] == nil }.count
        let held = !confirmDeletions && losing > 0 && (holding || CloudSyncEngine.isMassDeletion(losses + losing))
        if held { holding = true } else if confirmDeletions, losing > 0 { holding = false; losses = 0 }
        let results = writes.map { write -> CloudWriteResult in
            let row = rows[Bytes(write.path)], version = row?.version ?? 0, movedTo = moves[write.path]
            if held, write.source == nil, movedTo == nil { return .rejected(reason: CloudClient.massDeletion) }
            if write.source == nil, row?.source == nil { return .ok(version: version) }
            guard version == write.baseVersion || (row?.source == nil && write.baseVersion == 0) else {
                return .conflict(version: version, source: row?.source)
            }
            seq += 1
            if write.source == nil, movedTo == nil { losses += 1 }
            rows[Bytes(write.path)] = Row(source: write.source, version: version + 1, seq: seq, movedTo: write.source == nil ? movedTo : nil)
            return .ok(version: version + 1)
        }
        if lost != nil { throw URLError(.networkConnectionLost) }
        return CloudPushResult(results: results, paused: held ? .init(deleted: losses + losing, tracked: notes.count) : nil)
    }
}

extension FileManager {
    /// A write so near the one before that the file's date stays the same.
    func writeKeepingDate(_ text: String, to file: URL) throws {
        let date = try XCTUnwrap(attributesOfItem(atPath: file.path)[.modificationDate] as? Date)
        try XCTSkipIf(-date.timeIntervalSinceNow > FileDate.step, "Too slow a machine: the first write is old by now")
        try Data(text.utf8).write(to: file)
        try setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    }
}
