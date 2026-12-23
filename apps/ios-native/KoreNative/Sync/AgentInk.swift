import Foundation
import Observation

/// Agent ink (docs/agent-attribution.md): what agents wrote lately, read from
/// Kore Cloud's change feed and, on the Mac, from the vault's Git history too.
/// Each write is kept with the note's text from before it, so the lines it
/// added can be marked and Undo can put the text back. Writes group into runs (one agent, no gap over 30
/// minutes); a run stays inked for a day unless this iPhone keeps it, and the
/// runs since the owner last wrote are summed up on today's page.
///
/// Nothing is stored in the vault: the pulled writes live in the app's own
/// support folder, one file per vault, and kept runs in `kore.agentInk.kept`.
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

    /// The newest reason it gave for a note `matches` accepts.
    func reason(where matches: (String) -> Bool) -> String? {
        writes.last { matches($0.path) && $0.why?.isEmpty == false }?.why
    }

    /// The lines the run added to `path`, trimmed, blank lines left out:
    /// the ones its text has more of than the text before it.
    func addedLines(_ path: String) -> [String] {
        AgentInk.addedLines(from: before(path), to: after(path))
    }
}

/// Consecutive lines of a note that one run wrote (those between with no word
/// in them keep them together).
struct InkedStretch {
    let run: AgentRun
    /// The last line, trimmed.
    let line: String
    /// The first line, which wears the mark, and all of them to the last.
    let first: NSRange
    let range: NSRange
    /// The reasons its writes gave for these lines, in order, each once.
    let whys: [String]
}

/// What an Undo did, for the app to say.
struct InkUndo {
    var changed: [String] = []
    /// Lines the owner wrote in the notes taken back.
    var stayed = 0
    /// Notes not taken back all the way, and why.
    var left: [(path: String, why: NoteUndo.Left)] = []

    /// NoteUndo's words, then the note left alone.
    var words: String {
        var parts: [String] = []
        if !changed.isEmpty || left.isEmpty { parts.append(NoteUndo.words(stayed: stayed)) }
        if left.count == 1 {
            let name = ((left[0].path as NSString).lastPathComponent as NSString).deletingPathExtension
            parts.append("\u{201C}\(name)\u{201D} \(changed.contains(left[0].path) ? "went back only in part" : "was left as it is"): \(left[0].why.words).")
        } else if left.count > 1 {
            parts.append("\(left.count) notes could not go back all the way.")
        }
        return parts.joined(separator: " ")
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

    /// Pulled from Kore Cloud.
    private(set) var writes: [AgentWrite] = [] { didSet { week = Self.group(Self.merged(writes, history)) } }
    /// Read from the vault's Git history, which only the Mac has.
    private var history: [AgentWrite] = [] { didSet { week = Self.group(Self.merged(writes, history)) } }
    /// Both, each write once, as runs, oldest first.
    private var week: [AgentRun] = []
    /// The owner's newest commit there, for a Mac that never saw them write.
    private var ownerCommitMs: Int64 = 0
    /// The memory kit's own folder: its run log and agents' memory are not
    /// news on today's page.
    private var bookkeeping: String?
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
        return week.filter { $0.endMs >= since && !kept.contains($0.id) }.reversed()
    }

    /// The runs that started after the owner last wrote, but for those that
    /// only kept the memory's books.
    var away: [AgentRun] {
        let last = ownerLastMs > 0 ? ownerLastMs : ownerCommitMs
        return runs.filter { $0.startMs > last && $0.paths.contains { !Self.isInside(bookkeeping, $0) } }
    }

    /// `away` in words, one sentence per agent.
    var awaySummary: [String] { Self.summary(away, leavingOut: bookkeeping) }

    nonisolated private static func isInside(_ folder: String?, _ path: String) -> Bool {
        folder.map { path.hasPrefix($0 + "/") } ?? false
    }

    /// The inked runs that touched `path`.
    func runs(touching path: String) -> [AgentRun] { runs.filter { $0.paths.contains(path) } }

    /// Every run this week that touched `path`, kept ones included, newest
    /// first: the Agents section of About this note (Tauri's agentTouches).
    func touches(of path: String) -> [AgentRun] { touches { $0 == path } }

    /// The same for the notes `matches` accepts, those the run deleted left out.
    func touches(where matches: (String) -> Bool) -> [AgentRun] {
        let since = Int64(now().timeIntervalSince1970 * 1000) - Self.weekMs
        return week.filter { run in
            run.endMs >= since && run.paths.contains { matches($0) && run.kind(of: $0) != .deleted }
        }.reversed()
    }

    /// Where `runs` (newest first) wrote in the note at `path`, as it reads
    /// now: a stretch is a run's lines in a row.
    nonisolated static func stretches(of runs: [AgentRun], in path: String, text: String) -> [InkedStretch] {
        guard !runs.isEmpty else { return [] }
        let whole = text as NSString
        var lines: [(line: String, range: NSRange)] = []
        // Its properties are not lines of the page.
        var location = NoteFrontmatter(text).bodyOffset
        while location < whole.length {
            let (range, next) = AgentActivity.line(at: location, in: whole)
            let line = whole.substring(with: range).trimmingCharacters(in: .whitespaces)
            if AgentActivity.hasWords(line) { lines.append((line, range)) }
            location = next
        }
        var found: [InkedStretch] = []
        var taken = Set<String>()
        for run in runs {
            let added = Set(run.addedLines(path))
            guard !added.isEmpty else { continue }
            var reasons: [String: String] = [:]
            for write in run.writes where write.path == path {
                for line in addedLines(from: write.before, to: write.after) { reasons[line] = write.why }
            }
            var whys: [String] = []
            var last: InkedStretch?
            // Newest first: a line two runs wrote is the later one's.
            var mine = Set<String>()
            func close() {
                guard let stretch = last else { return }
                found.append(stretch)
                (last, whys) = (nil, [])
            }
            for (line, range) in lines {
                if added.contains(line), !taken.contains(line) {
                    if let why = reasons[line], !why.isEmpty, !whys.contains(why) { whys.append(why) }
                    mine.insert(line)
                    last = InkedStretch(run: run, line: line, first: last?.first ?? range, range: last.map { NSUnionRange($0.range, range) } ?? range, whys: whys)
                } else {
                    close()
                }
            }
            close()
            taken.formUnion(mine)
        }
        return found
    }

    /// One sentence per agent: "Claude edited 3 notes and added 1.", the
    /// notes inside `folder` not counted.
    static func summary(_ runs: [AgentRun], leavingOut folder: String? = nil) -> [String] {
        var order: [String] = []
        var added: [String: Set<String>] = [:], edited: [String: Set<String>] = [:]
        for run in runs.sorted(by: { $0.endMs > $1.endMs }) {
            if !order.contains(run.agent) { order.append(run.agent) }
            for path in run.paths where !isInside(folder, path) {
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

    /// The runs per agent, in the order they come.
    nonisolated static func byAgent(_ runs: [AgentRun]) -> [(agent: String, runs: [AgentRun])] {
        var order: [String] = []
        var theirs: [String: [AgentRun]] = [:]
        for run in runs {
            if theirs[run.agent] == nil { order.append(run.agent) }
            theirs[run.agent, default: []].append(run)
        }
        return order.map { ($0, theirs[$0] ?? []) }
    }

    /// Pulled writes and the history's, each once: a commit that only holds
    /// what sync pulled here says nothing new, nor does one commit made on
    /// two Macs.
    nonisolated static func merged(_ pulled: [AgentWrite], _ history: [AgentWrite]) -> [AgentWrite] {
        guard !history.isEmpty else { return pulled }
        struct Note: Hashable { let agent: String, path: String }
        struct Texts: Hashable { let note: Note, before: String?, after: String? }
        func note(_ write: AgentWrite) -> Note { Note(agent: AgentIdentity(write.agent).name, path: write.path) }
        /// Pulled, and in no commit seen so far.
        var uncommitted = Dictionary(grouping: pulled, by: note)
        var seen = Set<Texts>()
        return pulled + history.sorted { ($0.atMs, $0.seq) < ($1.atMs, $1.seq) }.filter { write in
            let its = note(write)
            guard seen.insert(Texts(note: its, before: write.before, after: write.after)).inserted else { return false }
            // A commit's time is in whole seconds.
            let waiting = uncommitted[its] ?? []
            let held = waiting.filter { $0.atMs < write.atMs + 1000 }
            guard !held.isEmpty else { return true }
            uncommitted[its] = waiting.filter { $0.atMs >= write.atMs + 1000 }
            let known = Set(held.flatMap { addedLines(from: $0.before, to: $0.after) })
            return !known.isSuperset(of: addedLines(from: write.before, to: write.after))
        }
    }

    /// The lines `after` has more of than `before`, trimmed, blank ones left out.
    nonisolated static func addedLines(from before: String?, to after: String?) -> [String] {
        guard let after else { return [] }
        var counts: [String: Int] = [:]
        for line in lines(before ?? "") { counts[line, default: 0] += 1 }
        return lines(after).filter { line in
            if let left = counts[line], left > 0 { counts[line] = left - 1; return false }
            return true
        }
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
        history = []
        ownerCommitMs = 0
        bookkeeping = MemoryWriter.load(root: root)?.config.systemPath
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

    /// This week's writes as the vault's Git history has them now, and when
    /// the owner last committed there (0: not this week).
    func setHistory(_ new: [AgentWrite], ownerMs: Int64) {
        guard new != history || ownerMs != ownerCommitMs else { return }
        ownerCommitMs = ownerMs
        if new != history { history = new }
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

    /// Takes `runs` of one agent out of the notes they touched, by NoteUndo's
    /// rule: what was written since, or between two of their writes, stays.
    @discardableResult
    func undo(_ runs: [AgentRun], in vault: Vault) -> InkUndo {
        let writes = runs.flatMap(\.writes).sorted { ($0.atMs, $0.seq) < ($1.atMs, $1.seq) }
        var result = InkUndo()
        for path in writes.map(\.path).reduce(into: [String](), { if !$0.contains($1) { $0.append($1) } }) {
            let edits = writes.filter { $0.path == path }.map { NoteUndo.Edit(before: $0.before, after: $0.after) }
            do {
                let plan = try vault.undo(edits, at: path)
                if plan.change != .none { result.changed.append(path) }
                if let left = plan.left { result.left.append((path, left)) } else { result.stayed += plan.stayed }
            } catch {
                result.left.append((path, .failed))
            }
        }
        // The ink stays while nothing could be taken back yet.
        if !result.changed.isEmpty || !result.left.contains(where: \.why.canRetry) { keep(runs.map(\.id)) }
        for path in result.changed { NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path) }
        return result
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
    /// Each launch starts from its seed alone: runs an earlier one kept or
    /// undid are forgotten.
    func seed(from file: String, vault: Vault) {
        struct Seed: Decodable { let path: String; let agent: String; let why: String?; let minutesAgo: Double; let added: String? }
        guard let data = FileManager.default.contents(atPath: file),
              let seeds = try? JSONDecoder().decode([Seed].self, from: data) else { return }
        writes = []
        kept = []
        UserDefaults.standard.removeObject(forKey: Self.keptKey)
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
