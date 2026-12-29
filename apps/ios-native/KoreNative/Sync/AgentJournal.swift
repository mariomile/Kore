import Foundation

/// The notes agents wrote, waiting for the backup (`.kore/agent-writes.jsonl`,
/// one JSON object per line; Tauri's git/agent_writes.rs). `kore mcp` adds a
/// line for each write it makes, and sync one for each it pulls. Only a vault
/// with a Git history keeps one.
enum AgentJournal {
    struct Entry: Codable, Equatable, Sendable {
        /// Milliseconds since 1970.
        let at: Int64
        let agent: String
        let email: String
        let path: String
        /// The reason the agent gave, when it gave one.
        var why: String?
    }

    private static func file(_ root: URL) -> URL { root.appending(path: ".kore/agent-writes.jsonl") }
    /// `record` and `clear` never meet halfway.
    private static let lock = NSLock()

    /// What it holds, and how many lines that was, broken ones included:
    /// `clear` takes that number.
    static func read(_ root: URL) -> (entries: [Entry], lines: Int) {
        guard let data = try? Data(contentsOf: file(root)) else { return ([], 0) }
        // Whole lines: one still being written has no end yet.
        let all = data.split(separator: newline, omittingEmptySubsequences: false).dropLast()
        return (all.compactMap { try? JSONDecoder().decode(Entry.self, from: Data($0)) }, all.count)
    }

    /// Adds what sync pulls, each agent under the name its commits carry.
    static func record(_ writes: [AgentWrite], in root: URL) throws {
        guard FileManager.default.fileExists(atPath: root.appending(path: ".git").path) else { return }
        var added = Data()
        for write in writes {
            let agent = AgentIdentity(write.agent)
            added += try JSONEncoder().encode(Entry(at: write.atMs, agent: agent.name, email: agent.email, path: write.path, why: write.why))
            added.append(newline)
        }
        try lock.withLock {
            let journal = file(root)
            try FileManager.default.createDirectory(at: journal.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Always at its end, also when `kore mcp` adds a line meanwhile.
            let descriptor = open(journal.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
            guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            try handle.write(contentsOf: added)
            try handle.close()
        }
    }

    /// Drops the first `count` lines; what was added since they were read stays.
    static func clear(_ count: Int, in root: URL) throws {
        try lock.withLock {
            var rest = try Data(contentsOf: file(root))[...]
            for _ in 0..<count {
                guard let end = rest.firstIndex(of: newline) else { break }
                if let entry = try? JSONDecoder().decode(Entry.self, from: Data(rest[..<end])) { committed.append((root, entry)) }
                rest = rest[(end + 1)...]
            }
            committed = committed.suffix(committedLimit)
            if rest.isEmpty {
                try FileManager.default.removeItem(at: file(root))
            } else {
                try Data(rest).write(to: file(root), options: .atomic)
            }
        }
    }

    /// The entry of the agent whose write the note at each path is, for the
    /// notes nobody wrote after it: also one the backup already committed.
    static func writers(of paths: some Sequence<String>, in vault: Vault) -> [String: Entry] {
        let root = vault.root
        var newest: [String: Entry] = [:]
        for entry in lock.withLock({ committed.filter { $0.root == root }.map(\.entry) }) + read(root).entries {
            if entry.at >= newest[VaultPath.canonical(entry.path)]?.at ?? 0 { newest[VaultPath.canonical(entry.path)] = entry }
        }
        return paths.reduce(into: [:]) { found, path in
            // A line comes after its write: a file changed later holds the owner's words too.
            guard let entry = newest[path], let written = vault.modified(path), Int64(written.timeIntervalSince1970 * 1000) <= entry.at else { return }
            found[path] = entry
        }
    }

    /// The last entries `clear` dropped: the backup and Kore Cloud each read
    /// the journal, and neither waits for the other.
    nonisolated(unsafe) private static var committed: [(root: URL, entry: Entry)] = []
    private static let committedLimit = 500

    private static let newline = UInt8(ascii: "\n")
}
