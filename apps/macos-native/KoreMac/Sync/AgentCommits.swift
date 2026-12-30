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

    /// The newest commit; nil when the vault has no Git history to read.
    static func head(of root: URL) -> String? {
        guard NoteGit.available, FileManager.default.fileExists(atPath: root.appending(path: ".git").path),
              let head = NoteGit.git(["rev-parse", "-q", "--verify", "HEAD"], in: root)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !head.isEmpty else { return nil }
        return head
    }

    /// Nil when the history is still at `known`, or there is none to read.
    static func week(of root: URL, known: String?, now: Date = .now) -> Week? {
        guard let head = head(of: root), head != known else { return nil }
        let since = Int64(now.timeIntervalSince1970 * 1000) - AgentInk.weekMs
        guard let commits = GitActivity.log(root, from: head, limit: commitLimit, sinceMs: since) else { return nil }
        let changes = commits.filter(\.author.isAgent).flatMap(\.writes).filter { $0.atMs >= since && VaultPath.isNote($0.path) }.prefix(noteLimit)
        guard let texts = GitBackup.texts(Set(changes.flatMap(\.blobs)), in: root) else { return nil }
        return Week(head: head, writes: changes.compactMap { AgentWrite($0, texts) }.sharingTexts(),
                    ownerMs: commits.filter { $0.author == .owner }.map(\.atMs).max() ?? 0)
    }
}

private extension AgentWrite {
    init?(_ write: ActivityWrite, _ texts: [String: String]) {
        guard case .agent(let agent) = write.author, let edit = write.edit(texts) else { return nil }
        // Its place in the ink is its commit's, the same at every read.
        self.init(path: write.path, agent: agent, why: write.why, atMs: write.atMs, seq: Int(write.moment.prefix(15), radix: 16) ?? 0,
                  before: edit.before, after: edit.after)
    }
}
