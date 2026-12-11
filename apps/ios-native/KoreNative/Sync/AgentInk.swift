import Foundation
import Observation

/// Agent ink on a client without git (docs/agent-attribution.md, "On a
/// client without git"): what agents wrote lately, read from Kore Cloud's
/// change feed. Each pulled write that names an `author` is kept with the
/// note's text from before it, so the lines it added can be marked and Undo
/// can put the text back. Writes group into runs (one agent, no gap over 30
/// minutes); a run stays inked for a day unless this iPhone keeps it, and the
/// runs since the owner last wrote are summed up on today's page.
///
/// Nothing is stored in the vault: the writes live in the app's own support
/// folder, one file per vault, and kept runs in `kore.agentInk.kept`.
struct AgentWrite: Codable, Equatable, Sendable {
    let path: String
    let agent: String
    let why: String?
    let atMs: Int64
    let seq: Int
    /// The note's text on this iPhone before the write; nil when it was new.
    let before: String?
    /// The text the write left; nil when it deleted the note.
    let after: String?
}

/// One agent's consecutive writes.
struct AgentRun: Identifiable, Equatable, Sendable {
    enum Kind: Sendable { case added, edited, deleted }

    /// `cloud:<agent>:<seq of its first write>`, the contract's id.
    let id: String
    let agent: String
    let writes: [AgentWrite]
    var startMs: Int64 { writes.first?.atMs ?? 0 }
    var endMs: Int64 { writes.last?.atMs ?? 0 }

    /// The notes it touched, in the order it first touched them.
    var paths: [String] {
        var seen = Set<String>()
        return writes.map(\.path).filter { seen.insert($0).inserted }
    }

    func kind(of path: String) -> Kind {
        let mine = writes.filter { $0.path == path }
        if mine.last?.after == nil { return .deleted }
        return mine.first?.before == nil ? .added : .edited
    }

    /// The note's text before the run touched it (nil: the run made it).
    func before(_ path: String) -> String? { writes.first { $0.path == path }?.before }
    /// The note's text when the run was done (nil: the run deleted it).
    func after(_ path: String) -> String? { writes.last { $0.path == path }?.after }

    /// The reasons its writes gave, in order, each once.
    var why: [String] {
        var seen = Set<String>()
        return writes.compactMap(\.why).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// The lines the run added to `path`, trimmed, blank lines left out:
    /// the ones its text has more of than the text before it.
    func addedLines(_ path: String) -> [String] {
        guard let after = after(path) else { return [] }
        var counts: [String: Int] = [:]
        for line in AgentInk.lines(before(path) ?? "") { counts[line, default: 0] += 1 }
        return AgentInk.lines(after).filter { line in
            if let n = counts[line], n > 0 { counts[line] = n - 1; return false }
            return true
        }
    }
}

@MainActor @Observable
final class AgentInk {
    static let shared = AgentInk()

    /// How long a run stays inked when nobody keeps it.
    nonisolated static let windowMs: Int64 = 24 * 60 * 60 * 1000
    /// How far back About this note looks for the agents that touched a note.
    nonisolated static let weekMs: Int64 = 7 * 24 * 60 * 60 * 1000
    /// The longest pause inside one run.
    nonisolated static let gapMs: Int64 = 30 * 60 * 1000
    private static let keptKey = "kore.agentInk.kept"
    private static let keptLimit = 300

    private(set) var writes: [AgentWrite] = []
    private(set) var kept: Set<String> = []
    /// When the owner last wrote on this iPhone (a save from an editor).
    private(set) var ownerLastMs: Int64 = 0
    /// Moves the clock in tests and previews; nil is now.
    var now: () -> Date = Date.init
    private var root: URL?

    private init() {
        kept = Set(UserDefaults.standard.stringArray(forKey: Self.keptKey) ?? [])
    }

    // MARK: Reading

    /// Runs inside the window and not kept, newest first.
    var runs: [AgentRun] {
        let since = Int64(now().timeIntervalSince1970 * 1000) - Self.windowMs
        return Self.group(writes).filter { $0.endMs >= since && !kept.contains($0.id) }.reversed()
    }

    /// The runs that started after the owner last wrote.
    var away: [AgentRun] { runs.filter { $0.startMs > ownerLastMs } }

    /// The inked runs that touched `path`.
    func runs(touching path: String) -> [AgentRun] { runs.filter { $0.paths.contains(path) } }

    /// Every run this week that touched `path`, kept ones included, newest
    /// first: the Agents section of About this note (Tauri's agentTouches).
    func touches(of path: String) -> [AgentRun] {
        let since = Int64(now().timeIntervalSince1970 * 1000) - Self.weekMs
        return Self.group(writes).filter { $0.endMs >= since && $0.paths.contains(path) }.reversed()
    }

    /// One sentence per agent: "Claude edited 3 notes and added 1."
    static func summary(_ runs: [AgentRun]) -> [String] {
        var order: [String] = []
        var added: [String: Set<String>] = [:], edited: [String: Set<String>] = [:]
        for run in runs.sorted(by: { $0.endMs > $1.endMs }) {
            if !order.contains(run.agent) { order.append(run.agent) }
            for path in run.paths {
                switch run.kind(of: path) {
                case .added: added[run.agent, default: []].insert(path)
                case .edited: edited[run.agent, default: []].insert(path)
                case .deleted: break
                }
            }
        }
        func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }
        return order.compactMap { agent in
            let made = added[agent] ?? []
            let changed = (edited[agent] ?? []).subtracting(made)
            var parts: [String] = []
            if !changed.isEmpty { parts.append("edited \(count(changed.count, "note"))") }
            if !made.isEmpty { parts.append("added \(changed.isEmpty ? count(made.count, "note") : String(made.count))") }
            return parts.isEmpty ? nil : "\(agent) \(parts.joined(separator: " and "))."
        }
    }

    /// Writes grouped into runs, oldest first.
    nonisolated static func group(_ writes: [AgentWrite]) -> [AgentRun] {
        var runs: [[AgentWrite]] = []
        var open: [String: Int] = [:]
        for write in writes.sorted(by: { ($0.atMs, $0.seq) < ($1.atMs, $1.seq) }) {
            if let i = open[write.agent], let last = runs[i].last, write.atMs - last.atMs <= gapMs {
                runs[i].append(write)
            } else {
                open[write.agent] = runs.count
                runs.append([write])
            }
        }
        return runs.map { AgentRun(id: "cloud:\($0[0].agent):\($0[0].seq)", agent: $0[0].agent, writes: $0) }
    }

    /// A note's lines as ink compares them: trimmed, blank ones left out.
    nonisolated static func lines(_ text: String) -> [String] {
        text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    // MARK: Writing

    /// Opens the ink of the vault at `root` (one store per vault).
    func open(_ root: URL) {
        guard self.root != root else { return }
        self.root = root
        writes = (try? Data(contentsOf: file(root))).flatMap { try? JSONDecoder().decode([AgentWrite].self, from: $0) } ?? []
        ownerLastMs = Int64(UserDefaults.standard.double(forKey: ownerKey(root)))
        prune()
    }

    /// Agents' writes sync just pulled.
    func record(_ new: [AgentWrite]) {
        guard !new.isEmpty else { return }
        writes.append(contentsOf: new.filter { write in !writes.contains { $0.seq == write.seq && $0.path == write.path } })
        prune()
        save()
        changed()
    }

    /// The owner wrote here: runs from now on count as "while you were away".
    func ownerWrote() {
        ownerLastMs = Int64(now().timeIntervalSince1970 * 1000)
        if let root { UserDefaults.standard.set(Double(ownerLastMs), forKey: ownerKey(root)) }
    }

    /// No more ink for these runs on this iPhone.
    func keep(_ ids: [String]) {
        var list = UserDefaults.standard.stringArray(forKey: Self.keptKey) ?? []
        list.append(contentsOf: ids.filter { !kept.contains($0) })
        list = Array(list.suffix(Self.keptLimit))
        UserDefaults.standard.set(list, forKey: Self.keptKey)
        kept = Set(list)
        changed()
    }

    /// Puts back the text from before the run, keeping what was written
    /// since (a three-way merge with the run's text as the base). A note
    /// the run made goes to the trash when nothing was added to it since.
    /// Returns the notes it changed.
    @discardableResult
    func undo(_ run: AgentRun, in vault: Vault) -> [String] {
        var touched: [String] = []
        for path in run.paths {
            let current = try? vault.read(path)
            let before = run.before(path), after = run.after(path)
            switch (before, current) {
            case (nil, nil): continue
            case (nil, let current?):
                guard after.map({ NoteMerge.same($0, current) }) ?? false else { continue }
                _ = try? vault.trash(path)
                touched.append(path)
            case (let before?, nil):
                _ = try? vault.save(before, to: path, base: "")
                touched.append(path)
            case (let before?, let current?):
                let restored = after.flatMap { NoteMerge.same($0, current) ? before : NoteMerge.merge(base: $0, ours: current, theirs: before, newer: .theirs) } ?? before
                guard !NoteMerge.same(restored, current) else { continue }
                _ = try? vault.save(restored, to: path, base: current)
                touched.append(path)
            }
        }
        keep([run.id])
        for path in touched { NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path) }
        return touched
    }

    // MARK: Store

    /// Writes are kept a week: About this note lists the week's agent runs.
    private func prune() {
        let since = Int64(now().timeIntervalSince1970 * 1000) - Self.weekMs
        writes.removeAll { $0.atMs < since }
    }

    private func save() {
        guard let root else { return }
        let url = file(root)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(writes).write(to: url, options: .atomic)
    }

    private func changed() {
        NotificationCenter.default.post(name: .koreAgentInkChanged, object: nil)
    }

    private func file(_ root: URL) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let name = root.standardizedFileURL.path.data(using: .utf8)!.base64EncodedString()
            .replacingOccurrences(of: "/", with: "_").suffix(80)
        return support.appendingPathComponent("AgentInk/\(name).json")
    }

    private func ownerKey(_ root: URL) -> String { "kore.agentInk.ownerLast.\(root.standardizedFileURL.path)" }

    #if DEBUG
    /// UI tests: `-KoreAgentInkSeed <json>` writes runs as if pulled, each
    /// `{ "path", "agent", "why"?, "minutesAgo", "added" }`: the note on disk
    /// as the text after, and the same text without the `added` line before.
    func seed(from file: String, vault: Vault) {
        struct Seed: Decodable { let path: String; let agent: String; let why: String?; let minutesAgo: Double; let added: String? }
        guard let data = FileManager.default.contents(atPath: file),
              let seeds = try? JSONDecoder().decode([Seed].self, from: data) else { return }
        let nowMs = Int64(now().timeIntervalSince1970 * 1000)
        record(seeds.enumerated().compactMap { index, seed in
            guard let after = try? vault.read(seed.path) else { return nil }
            let before = seed.added.map { line in after.components(separatedBy: "\n").filter { $0 != line }.joined(separator: "\n") }
            return AgentWrite(path: seed.path, agent: seed.agent, why: seed.why, atMs: nowMs - Int64(seed.minutesAgo * 60_000),
                              seq: 1_000_000 + index, before: seed.added == nil ? nil : before, after: after)
        })
    }
    #endif
}

extension Notification.Name {
    static let koreAgentInkChanged = Notification.Name("koreAgentInkChanged")
}
