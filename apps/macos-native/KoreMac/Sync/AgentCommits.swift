import Foundation

/// Agents in the vault's Git history (Tauri's agent-commits.ts and
/// agent-ink.ts): before the owner's commit, each agent's notes are committed
/// on their own, authored by the agent and closed by who (`Kore-Agent`) and,
/// when it said so, why (`Kore-Why`). Reading them back tells every client
/// who wrote what.
enum AgentCommits {
    static let agentTrailer = "Kore-Agent", whyTrailer = "Kore-Why"

    /// One agent's notes written for one reason, or for none.
    private struct Group {
        let agent: String
        let email: String
        let why: String?
        var paths: [String] = []
        /// When it last wrote.
        var at: Int64
    }

    /// In the order first written. A note written for two reasons goes with
    /// the first: a commit holds the file, not the edit.
    private static func groups(_ entries: [AgentJournal.Entry]) -> [Group] {
        struct Key: Hashable { let email: String, why: String? }
        struct Taken: Hashable { let email: String, path: String }
        var groups: [Group] = []
        var places: [Key: Int] = [:]
        var taken: [Taken: Int] = [:]
        for entry in entries {
            let why = entry.why.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.flatMap { $0.isEmpty ? nil : $0 }
            let key = Key(email: entry.email, why: why), note = Taken(email: entry.email, path: entry.path)
            let place = taken[note] ?? places[key] ?? groups.count
            if place == groups.count {
                groups.append(Group(agent: AgentIdentity(entry.agent).name, email: entry.email, why: why, at: entry.at))
                places[key] = place
            }
            if taken.updateValue(place, forKey: note) == nil { groups[place].paths.append(entry.path) }
            groups[place].at = max(groups[place].at, entry.at)
        }
        return groups
    }

    /// Commits what the journal holds, a commit per agent and reason, then
    /// empties it; false when there was nothing to do. After a failure the
    /// journal waits for the next backup, and this one goes on.
    static func commitJournal(in root: URL, identity: [String]) -> Bool {
        let journal = AgentJournal.read(root)
        // A merge left open is not an agent's to close.
        guard journal.lines > 0, GitBackup.git(["rev-parse", "-q", "--verify", "MERGE_HEAD"], in: root)?.code != 0 else { return false }
        // Nothing, before the first commit.
        let listed = GitBackup.git(["ls-tree", "-r", "-z", "--name-only", "HEAD"], in: root)
        let tracked = Set(listed?.code == 0 ? listed!.out.split(separator: "\0").map(String.init) : [])
        for group in groups(journal.entries) {
            let paths = group.paths.filter { path in
                isNoteOfTheirs(path) && (tracked.contains(path) || FileManager.default.fileExists(atPath: root.appending(path: path).path))
            }
            guard commit(paths, of: group, in: root, identity: identity) else { return true }
        }
        try? AgentJournal.clear(journal.lines, in: root)
        return true
    }

    /// False when git could not commit; `paths` as they were in HEAD need none.
    private static func commit(_ paths: [String], of group: Group, in root: URL, identity: [String]) -> Bool {
        guard !paths.isEmpty else { return true }
        // From HEAD, so nothing staged earlier rides along.
        guard GitBackup.git(["reset", "-q"], in: root)?.code == 0 else { return false }
        for start in stride(from: 0, to: paths.count, by: 200) {
            // Its code is not asked: an ignored note is refused, the rest are staged.
            _ = GitBackup.git(["--literal-pathspecs", "add", "-A", "--"] + paths[start..<min(start + 200, paths.count)], in: root)
        }
        guard let status = GitBackup.git(["status", "--porcelain", "-z", "--untracked-files=no"], in: root), status.code == 0 else { return false }
        let staged = status.out.split(separator: "\0").map(String.init).filter { $0.count > 3 && $0.first != " " }
        guard !staged.isEmpty else { return true }
        let trailers = ["\(agentTrailer): \(group.agent)"] + (group.why.map { ["\(whyTrailer): \($0)"] } ?? [])
        let made = GitBackup.git(identity + ["commit", "-q", "--author=\(group.agent) <\(group.email)>",
                                             "-m", GitBackup.message(staged), "-m", trailers.joined(separator: "\n")],
                                 in: root, env: ["GIT_AUTHOR_DATE": "\(group.at / 1000) +0000"])
        return made?.code == 0
    }

    /// A path of the vault, and not Kore's own bookkeeping.
    private static func isNoteOfTheirs(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.split(separator: "/").contains("..")
            && (!path.hasPrefix(".kore/") || path.hasPrefix(".kore/proposals/"))
    }

    // MARK: Reading them back

    /// The newest commits read (ACTIVITY_LIMIT), and the most notes of them.
    private static let commitLimit = 200, noteLimit = 2000

    /// The week before `now` in the history: what agents wrote, each note's
    /// text before and after, when the owner last committed, and the commit
    /// it was read at.
    struct Week {
        let head: String
        let writes: [AgentWrite]
        /// 0: not this week.
        let ownerMs: Int64
    }

    /// Nil when the history is still at `known`, or there is none to read.
    static func week(of root: URL, known: String?, now: Date = .now) -> Week? {
        guard NoteGit.available, FileManager.default.fileExists(atPath: root.appending(path: ".git").path),
              let head = NoteGit.git(["rev-parse", "-q", "--verify", "HEAD"], in: root)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !head.isEmpty, head != known else { return nil }
        let since = Int64(now.timeIntervalSince1970 * 1000) - AgentInk.weekMs
        let format = ["%x1e%H", "%at", "%an", "%ae", "%(trailers:key=\(agentTrailer),valueonly,separator=%x1d)",
                      "%(trailers:key=\(whyTrailer),valueonly,separator=%x1d)", ""].joined(separator: "%x1f")
        guard let log = NoteGit.git(["log", "-n", String(commitLimit), "--since=\(since / 1000)", "--raw", "--no-abbrev", "-M", "-z",
                                     "--format=\(format)"], in: root) else { return nil }
        let owner = ActivityLog.identity(root)
        let commits = log.split(separator: "\u{1e}").compactMap { Commit($0, owner: owner) }
        let changes = commits.filter { $0.atMs >= since }.flatMap(\.agentChanges).filter { VaultPath.isNote($0.path) }.prefix(noteLimit)
        guard let texts = GitBackup.texts(Set(changes.flatMap { [$0.before, $0.after].compactMap { $0 } }), in: root) else { return nil }
        return Week(head: head, writes: changes.compactMap { $0.write(texts) }.sharingTexts(),
                    ownerMs: commits.filter { $0.author == .owner }.map(\.atMs).max() ?? 0)
    }

    /// One commit of the log.
    private struct Commit {
        let id: String
        let author: ActivityAuthor
        let atMs: Int64
        let why: String?
        /// ":<mode> <mode> <id> <id> <kind>", then the path; a rename has the
        /// old one before it.
        private let raw: [String]

        init?(_ record: Substring, owner: (name: String, email: String)?) {
            let fields = record.split(separator: "\u{1f}", maxSplits: 6, omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 7, let seconds = Int64(fields[1]) else { return nil }
            id = fields[0]
            atMs = seconds * 1000
            author = ActivityLog.author(name: fields[2], email: fields[3], agent: NoteGit.trailer(fields[4]), owner: owner)
            why = NoteGit.trailer(fields[5])
            raw = fields[6].split(separator: "\0").map { $0.trimmingCharacters(in: .newlines) }.filter { !$0.isEmpty }
        }

        /// The notes an agent changed in it; none when no agent made it.
        var agentChanges: [Change] {
            guard case .agent(let agent) = author else { return [] }
            var changes: [Change] = []
            var parts = raw[...]
            while let head = parts.popFirst()?.split(separator: " "), head.count == 5, var path = parts.popFirst() {
                if head[4].hasPrefix("R") {
                    guard let renamed = parts.popFirst() else { break }
                    path = renamed
                }
                func text(_ id: Substring) -> String? { id.allSatisfy { $0 == "0" } ? nil : String(id) }
                changes.append(Change(commit: id, agent: agent, why: why, atMs: atMs, path: path, before: text(head[2]), after: text(head[3])))
            }
            return changes
        }
    }

    /// One note in one agent's commit, its texts still by their Git ids.
    private struct Change {
        let commit: String
        let agent: String
        let why: String?
        let atMs: Int64
        let path: String
        /// Nil: there was no note.
        let before: String?
        let after: String?

        func write(_ texts: [String: String]) -> AgentWrite? {
            if let before, texts[before] == nil { return nil }
            if let after, texts[after] == nil { return nil }
            // Its place in the ink is its commit's, the same at every read.
            return AgentWrite(path: path, agent: agent, why: why, atMs: atMs, seq: Int(commit.prefix(15), radix: 16) ?? 0,
                              before: before.flatMap { texts[$0] }, after: after.flatMap { texts[$0] })
        }
    }
}
