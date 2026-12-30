import Foundation

/// The vault's activity as its Git history keeps it: a commit is one author's,
/// an agent's named by its `Kore-Agent` trailer, and each note in it one write.
struct GitActivity: ActivitySource {
    /// Commits asked for at once, and how many are read for one page before it
    /// is handed over as it is.
    private static let commits = 200, mostCommits = 2000
    /// Writes that make a page.
    static let pageSize = 60

    let root: URL

    /// Nil when the vault has no Git history to read.
    init?(root: URL) {
        guard AgentCommits.head(of: root) != nil else { return nil }
        self.root = root
    }

    struct Failure: LocalizedError { var errorDescription: String? { "Git could not read the vault’s history." } }

    func page(ofOwner: Bool, after: String?) async throws -> Page {
        let root = root
        return try await Task.detached(priority: .userInitiated) {
            // "<commit> <skip>": counted from the commit the first page began
            // at, so one made meanwhile moves nothing.
            let place = after?.split(separator: " ")
            guard let head = place.map({ String($0[0]) }) ?? AgentCommits.head(of: root) else { throw Failure() }
            let start = place.flatMap { Int($0[1]) } ?? 0
            var writes: [ActivityWrite] = [], skip = start
            while true {
                guard let commits = Self.log(root, from: head, skip: skip, limit: Self.commits) else { throw Failure() }
                skip += commits.count
                writes += commits.filter { ($0.author == .owner) == ofOwner }.flatMap(\.writes)
                if commits.count < Self.commits { return (writes, nil) }
                if writes.count >= Self.pageSize || skip - start >= Self.mostCommits { return (writes, "\(head) \(skip)") }
            }
        }.value
    }

    func texts(of writes: [ActivityWrite]) async throws -> [String: NoteUndo.Edit] {
        let root = root
        return try await Task.detached(priority: .userInitiated) {
            guard let texts = GitBackup.texts(Set(writes.flatMap(\.blobs)), in: root) else { throw Failure() }
            return writes.reduce(into: [:]) { $0[$1.id] = $1.edit(texts) }
        }.value
    }

    // MARK: The log

    /// One commit, with the notes it changed.
    struct Commit {
        let id: String
        let author: ActivityAuthor
        let atMs: Int64
        let writes: [ActivityWrite]
    }

    /// The commits from `start`, newest first; nil when Git can't read them.
    static func log(_ root: URL, from start: String, skip: Int = 0, limit: Int, sinceMs: Int64? = nil) -> [Commit]? {
        let format = ["%x1e%H", "%at", "%an", "%ae", "%(trailers:key=\(AgentCommits.agentTrailer),valueonly,separator=%x1d)",
                      "%(trailers:key=\(AgentCommits.whyTrailer),valueonly,separator=%x1d)", ""].joined(separator: "%x1f")
        let since = sinceMs.map { ["--since=\($0 / 1000)"] } ?? []
        guard let log = NoteGit.git(["log", "-n", String(limit), "--skip=\(skip)"] + since + ["--raw", "--no-abbrev", "-M", "-z", "--format=\(format)", start, "--"], in: root)
        else { return nil }
        let owner = identity(root)
        return log.split(separator: "\u{1e}").compactMap { Commit($0, owner: owner) }
    }

    /// The identity the vault's repository commits the owner's work as.
    static func identity(_ root: URL) -> (name: String, email: String)? {
        guard let name = NoteGit.git(["config", "user.name"], in: root)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let email = NoteGit.git(["config", "user.email"], in: root)?.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return nil }
        return (name, email)
    }

    /// The agent trailer wins, then the host, then a writer that isn't the
    /// owner under its own name, else the owner (activityAuthor, byOwner).
    static func author(name: String, email: String, agent: String?, owner: (name: String, email: String)?) -> ActivityAuthor {
        if let agent, !agent.isEmpty { return .agent(agent) }
        if name == "Kore host" { return .host }
        let address = email.trimmingCharacters(in: .whitespaces).lowercased()
        let agentAddress = address.hasSuffix("@agents.kore") || address == "noreply@anthropic.com"
        let githubPerson = address.range(of: #"^(?!.*\[bot\]@)[^@]+@users\.noreply\.github\.com$"#, options: .regularExpression) != nil
        func squash(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let byOwner = !agentAddress && (owner == nil || address == "backup@kore.local" || githubPerson
            || address == owner!.email.lowercased() || (!squash(name).isEmpty && squash(name) == squash(owner!.name)))
        if byOwner { return .owner }
        let raw = name.trimmingCharacters(in: .whitespaces).isEmpty ? String(address.split(separator: "@").first ?? "") : name.trimmingCharacters(in: .whitespaces)
        guard raw.range(of: #"^[a-z0-9]+(?:[-_.][a-z0-9]+)*$"#, options: .regularExpression) != nil else { return raw.isEmpty ? .owner : .agent(raw) }
        let words = raw.replacingOccurrences(of: #"[-_.]+"#, with: " ", options: .regularExpression)
        return .agent(words.prefix(1).uppercased() + words.dropFirst())
    }
}

extension GitActivity.Commit {
    init?(_ record: Substring, owner: (name: String, email: String)?) {
        let fields = record.split(separator: "\u{1f}", maxSplits: 6, omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 7, let seconds = Int64(fields[1]) else { return nil }
        let id = fields[0], why = NoteGit.trailer(fields[5])
        let author = GitActivity.author(name: fields[2], email: fields[3], agent: NoteGit.trailer(fields[4]), owner: owner)
        // ":<mode> <mode> <id> <id> <kind>", then the path; a rename has the
        // old one before it.
        var parts = fields[6].split(separator: "\0").map { $0.trimmingCharacters(in: .newlines) }.filter { !$0.isEmpty }[...]
        var writes: [ActivityWrite] = []
        while let head = parts.popFirst()?.split(separator: " "), head.count == 5, var path = parts.popFirst() {
            var old: String?
            if head[4].hasPrefix("R") {
                guard let renamed = parts.popFirst() else { break }
                (old, path) = (path, renamed)
            }
            // Kore's own bookkeeping is not a note anyone changed.
            guard !path.hasPrefix(".kore/") else { continue }
            func text(_ id: Substring) -> String? { id.allSatisfy { $0 == "0" } ? nil : String(id) }
            let before = text(head[2]), after = text(head[3])
            writes.append(ActivityWrite(id: "\(id):\(path)", moment: id, author: author, atMs: seconds * 1000, why: why, path: path, oldPath: old,
                                        kind: old != nil ? .renamed : before == nil ? .added : after == nil ? .deleted : .modified,
                                        texts: .git(before: before, after: after)))
        }
        self.init(id: id, author: author, atMs: seconds * 1000, writes: writes)
    }
}

extension ActivityWrite {
    /// The Git ids of its texts.
    var blobs: [String] {
        if case .git(let before, let after) = texts { [before, after].compactMap(\.self) } else { [] }
    }

    /// Its texts, from those of its Git ids; nil when one is not there.
    func edit(_ texts: [String: String]) -> NoteUndo.Edit? {
        guard case .git(let before, let after) = self.texts else { return nil }
        if let before, texts[before] == nil { return nil }
        if let after, texts[after] == nil { return nil }
        return NoteUndo.Edit(before: before.flatMap { texts[$0] }, after: after.flatMap { texts[$0] })
    }
}
