import Foundation
import Observation

/// Git backup, the Kore app's GitHub sync on the Mac (packages/core/src/sync/
/// engine.ts): a vault that is a Git repository with a remote is committed a
/// minute after the last save and pushed. Other devices' commits come in
/// with a merge that never drops a side (Tauri's git/merge.rs): a note both
/// changed is merged the way Kore merges notes, or keeps git's markers for
/// review; an edit beats a deletion; a file both changed keeps the other
/// copy beside it. The cycle stops before a merge or a commit would delete
/// a large part of the vault. What agents wrote is committed first, under
/// their names (AgentCommits), and read back for the ink on the page.
///
/// It uses the GitHub sign-in the Kore app keeps in the Keychain (service
/// "kore", "github-auth"), sent as a header through git's environment, never
/// on the command line or on disk. It holds while the Kore app runs, so one
/// app commits at a time.
@MainActor
@Observable
final class GitBackup {
    static let shared = GitBackup()
    static let key = "kore.mac.gitBackup"

    enum State: Equatable {
        case off, idle, saving, offline(String), paused(String), failed(String)
    }

    private(set) var state: State = .off
    private(set) var lastBackup: Date?
    private(set) var remote: String?
    var holds: () -> Bool = { false }
    private var root: URL?
    private var pending: DispatchWorkItem?
    private var signing: Task<Void, Never>?
    private var timer: Timer?
    private var busy = false
    /// The commit the agents' week was last read at, and which read is newest.
    private var agentsReadAt: String?
    private var agentsRead = 0

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    func attach(_ store: VaultStore) {
        root = store.vault.root
        let root = store.vault.root
        Task {
            let found = await Task.detached { Self.git(["remote", "get-url", "origin"], in: root)?.out.trimmingCharacters(in: .whitespacesAndNewlines) }.value
            remote = found.flatMap { $0.isEmpty ? nil : $0 }
            state = remote == nil || !Self.enabled ? .off : .idle
            if remote != nil { soon(delay: 5) }
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in
            MainActor.assumeIsolated {
                GitBackup.shared.soon(delay: 0)
                GitBackup.shared.readAgents()
            }
        }
        timer?.tolerance = 60
        agentsReadAt = nil
        readAgents()
    }

    /// Hands the ink what the history says agents wrote, when it has moved:
    /// after a backup, and now and then for what another app committed.
    private func readAgents() {
        guard let root else { return }
        agentsRead += 1
        let (turn, known) = (agentsRead, agentsReadAt)
        Task {
            let week = await Task.detached(priority: .utility) { AgentCommits.week(of: root, known: known) }.value
            guard turn == agentsRead, let week else { return }
            agentsReadAt = week.head
            AgentInk.shared.setHistory(week.writes, ownerMs: week.ownerMs)
        }
    }

    /// An agent wrote here: its notes are committed at once, before the
    /// owner's next edit of them could go in its commit (a commit holds the
    /// file, not the edit). They go up with the next backup.
    func agentWrote() {
        signing?.cancel()
        signing = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, Self.enabled, remote != nil, let root, !busy, !holds() else { return }
            busy = true
            await Task.detached { Self.commitAgents(in: root) }.value
            busy = false
            readAgents()
        }
    }

    /// A save: back up a minute after the last one.
    func noteSaved() { soon(delay: 60) }

    func soon(delay: TimeInterval) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in Task { @MainActor in await self?.cycle() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Commit, bring in, push. `allowDeletions` is the user's "Back up anyway".
    func cycle(allowDeletions: Bool = false) async {
        guard Self.enabled, remote != nil, let root, !busy, !holds() else { return }
        busy = true
        state = .saving
        // GitHubAuth renews an expiring app token and keeps the new one.
        let token = try? await GitHubAuth.shared.token()
        let outcome = await Task.detached { Self.run(root: root, token: token, allowDeletions: allowDeletions) }.value
        busy = false
        readAgents()
        switch outcome {
        case .ok: state = .idle; lastBackup = Date()
        case .offline(let why): state = .offline(why)
        case .paused(let why): state = .paused(why)
        case .failed(let why): state = .failed(why)
        }
    }

    enum Outcome: Sendable, Equatable { case ok, offline(String), paused(String), failed(String) }

    nonisolated static func run(root: URL, token: String?, allowDeletions: Bool) -> Outcome {
        guard var changes = changed(in: root) else { return .failed("Git could not read this vault.") }
        let identity = Self.identity(in: root)
        if !allowDeletions, let deleted = massDeletion(changes, in: root) {
            return .paused("\(deleted) notes are gone from this Mac. Backup paused so GitHub keeps them.")
        }
        if AgentCommits.commitJournal(in: root, identity: identity), let left = changed(in: root) { changes = left }
        if !changes.isEmpty {
            guard git(["add", "-A"], in: root) != nil else { return .failed("Git could not stage the changes.") }
            let message = Self.message(changes)
            guard let commit = git(identity + ["commit", "-q", "-m", message], in: root), commit.code == 0 else { return .failed("Git could not commit.") }
        }
        let auth = token.map(auth) ?? [:]
        let fetched = git(["fetch", "-q", "origin"], in: root, env: auth, timeout: 60)
        // A lapsed sign-in is not a network problem: it never mends itself.
        if let fetched, fetched.code != 0, refused(fetched.err) { return .failed(signInAgain) }
        guard fetched?.code == 0 else {
            return .offline("GitHub is out of reach. Changes are saved here and go up on the next try.")
        }
        var upstream = git(["rev-parse", "--abbrev-ref", "@{u}"], in: root)?.out.trimmingCharacters(in: .whitespacesAndNewlines)
        // A vault just connected to a repository that already has history:
        // follow its branch, so the merge below brings that history in.
        if upstream?.isEmpty != false, let branch = git(["rev-parse", "--abbrev-ref", "HEAD"], in: root)?.out.trimmingCharacters(in: .whitespacesAndNewlines),
           !branch.isEmpty, git(["rev-parse", "--verify", "-q", "refs/remotes/origin/\(branch)"], in: root)?.code == 0,
           git(["branch", "-q", "--set-upstream-to=origin/\(branch)"], in: root)?.code == 0 {
            upstream = "origin/\(branch)"
        }
        if let upstream, !upstream.isEmpty,
           let counts = git(["rev-list", "--left-right", "--count", "HEAD...@{u}"], in: root)?.out.split(whereSeparator: \.isWhitespace),
           counts.count == 2, let behind = Int(counts[1]), behind > 0 {
            let unmerged = Outcome.failed("Changes from GitHub couldn’t be merged. Nothing was changed here.")
            // Asked before any file moves: undoing a merge would also undo
            // what was saved here while the fetch ran.
            guard let gone = deletedByMerge(root: root) else { return unmerged }
            let tracked = git(["ls-files"], in: root)?.out.split(separator: "\n").count ?? 0
            if !allowDeletions, gone > 20, Double(gone) > Double(tracked) * 0.1 {
                return .paused("GitHub's copy would delete \(gone) notes here. Backup paused so nothing is lost.")
            }
            let merge = git(identity + ["merge", "-q", "--no-edit", "--allow-unrelated-histories", "@{u}"], in: root, timeout: 120)
            if merge?.code != 0, !settleConflicts(root: root, identity: identity) {
                _ = git(["merge", "--abort"], in: root)
                return unmerged
            }
        }
        let pushArgs = upstream?.isEmpty == false ? ["push", "-q"] : ["push", "-q", "-u", "origin", "HEAD"]
        guard let push = git(pushArgs, in: root, env: auth, timeout: 120) else { return .offline("GitHub is out of reach.") }
        if push.code != 0 {
            if refused(push.err) { return .failed(signInAgain) }
            return .failed(push.err.split(separator: "\n").first.map(String.init) ?? "GitHub refused the push.")
        }
        return .ok
    }

    /// The agents' own commits, and nothing of the owner's.
    nonisolated static func commitAgents(in root: URL) {
        guard let changes = changed(in: root), massDeletion(changes, in: root) == nil else { return }
        _ = AgentCommits.commitJournal(in: root, identity: identity(in: root))
    }

    /// What is not committed yet, as `git status` lists it.
    nonisolated private static func changed(in root: URL) -> [String]? {
        git(["status", "--porcelain", "-z"], in: root)?.out.split(separator: "\0").map(String.init).filter { $0.count > 3 }
    }

    /// How many notes are gone, when that is a large part of the vault.
    nonisolated private static func massDeletion(_ changes: [String], in root: URL) -> Int? {
        let deleted = changes.filter { $0.hasPrefix(" D") || $0.hasPrefix("D ") }.count
        guard deleted > 20 else { return nil }
        let tracked = git(["ls-files"], in: root)?.out.split(separator: "\n").count ?? 0
        return Double(deleted) > Double(tracked) * 0.1 ? deleted : nil
    }

    /// How many files here the merge with the remote would delete, worked out
    /// without touching one (`merge-tree`). Nil when git can't say.
    nonisolated private static func deletedByMerge(root: URL) -> Int? {
        // Exit 1 is a merge with clashes: its tree still comes first.
        guard let merged = git(["merge-tree", "--write-tree", "--allow-unrelated-histories", "HEAD", "@{u}"], in: root, timeout: 120),
              merged.code == 0 || merged.code == 1, let tree = merged.out.split(separator: "\n").first.map(String.init),
              let diff = git(["diff", "--diff-filter=D", "--name-only", "HEAD", tree], in: root), diff.code == 0 else { return nil }
        return diff.out.split(separator: "\n").count
    }

    /// Labels of a note's two sides when both stay marked: product words,
    /// never branch names (Tauri's OUR_LABEL, THEIR_LABEL).
    nonisolated static let ourLabel = "this device", theirLabel = "other device"

    /// After `git merge` stopped on conflicts: every conflicted path settled
    /// as Tauri's git/merge.rs settles it, then the merge committed with both
    /// parents. False when there was no conflict to settle (git failed for
    /// another reason), so the caller aborts.
    nonisolated private static func settleConflicts(root: URL, identity: [String]) -> Bool {
        guard let listed = git(["ls-files", "-u", "-z"], in: root), listed.code == 0 else { return false }
        // "<mode> <blob> <stage>\t<path>": stage 1 the common base, 2 this Mac, 3 the other device.
        var stages: [String: [Int: String]] = [:]
        for entry in listed.out.split(separator: "\0") {
            guard let tab = entry.firstIndex(of: "\t") else { continue }
            let fields = entry[..<tab].split(separator: " ")
            guard fields.count == 3, let stage = Int(fields[2]) else { continue }
            stages[String(entry[entry.index(after: tab)...]), default: [:]][stage] = String(fields[1])
        }
        guard !stages.isEmpty else { return false }
        let newer: NoteMerge.Newer = commitTime("@{u}", in: root) > commitTime("HEAD", in: root) ? .theirs : .ours
        for (path, sides) in stages.sorted(by: { $0.key < $1.key }) {
            switch (sides[2], sides[3]) {
            case (let ours?, let theirs?):
                guard let mine = blob(ours, in: root), let other = blob(theirs, in: root) else { return false }
                if isBinary(mine) || isBinary(other) {
                    // Markers would break the bytes: this Mac's file stays, the other sits beside it.
                    let copy = ConflictCopy.place(for: other, beside: path, in: root)
                    guard put(mine, at: path, in: root), put(other, at: copy, in: root),
                          git(["add", "--", path, copy], in: root)?.code == 0 else { return false }
                    continue
                }
                let base = sides[1].flatMap { blob($0, in: root) } ?? Data()
                // Only real text goes through Kore's merge: git's works on
                // bytes, so another encoding keeps its accents.
                let text = { (data: Data) in String(validating: data, as: UTF8.self) }
                let settled: Data
                if CloudSyncEngine.isNotePath(path), let baseText = text(base), let myText = text(mine), let otherText = text(other),
                   let merged = NoteMerge.merge(base: baseText, ours: myText, theirs: otherText, newer: newer) {
                    settled = Data(merged.utf8)
                } else {
                    guard let withMarkers = markers(base: base, ours: mine, theirs: other) else { return false }
                    settled = withMarkers
                }
                guard put(settled, at: path, in: root), git(["add", "--", path], in: root)?.code == 0 else { return false }
            case (let kept?, nil), (nil, let kept?):
                // Edited on one side, deleted on the other: the edit stays.
                guard let data = blob(kept, in: root), put(data, at: path, in: root),
                      git(["add", "--", path], in: root)?.code == 0 else { return false }
            case (nil, nil):
                guard git(["rm", "-q", "--cached", "--ignore-unmatch", "--", path], in: root)?.code == 0 else { return false }
            }
        }
        // Tauri's words for any merge that had to settle a clash.
        return git(identity + ["commit", "-q", "--no-edit", "-m", "Merge changes from other devices (conflicts to review)"], in: root)?.code == 0
    }

    /// Both sides in one file with git's markers, labelled for people.
    nonisolated private static func markers(base: Data, ours: Data, theirs: Data) -> Data? {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kore-merge-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return nil }
        let files = [("ours", ours), ("base", base), ("theirs", theirs)].map { (url: folder.appending(path: $0.0), data: $0.1) }
        do {
            for file in files { try file.data.write(to: file.url) }
        } catch {
            return nil
        }
        // Exit status is the number of clashes; below zero is an error.
        guard let merged = runGit(["merge-file", "-p", "-L", ourLabel, "-L", "base", "-L", theirLabel] + files.map(\.url.path), in: folder),
              merged.code >= 0, merged.code < 128 else { return nil }
        return merged.out
    }

    /// Git's own test: a NUL byte in the first 8,000 bytes.
    nonisolated private static func isBinary(_ data: Data) -> Bool { data.prefix(8000).contains(0) }

    nonisolated private static func blob(_ id: String, in root: URL) -> Data? {
        guard let read = runGit(["cat-file", "blob", id], in: root), read.code == 0 else { return nil }
        return read.out
    }

    /// The texts with these ids, in one git command; nil when git can't say.
    nonisolated static func texts(_ ids: Set<String>, in root: URL) -> [String: String]? {
        guard !ids.isEmpty else { return [:] }
        guard let read = runGit(["cat-file", "--batch"], in: root, input: Data((ids.joined(separator: "\n") + "\n").utf8), timeout: 60),
              read.code == 0 else { return nil }
        // "<id> blob <size>", the text, a line end; "<id> missing" has no text.
        var texts: [String: String] = [:]
        var rest = read.out[...]
        while let end = rest.firstIndex(of: 10) {
            let head = String(decoding: rest[..<end], as: UTF8.self).split(separator: " ")
            rest = rest[(end + 1)...]
            guard head.count == 3, let size = Int(head[2]), rest.count > size else { continue }
            texts[String(head[0])] = String(decoding: rest.prefix(size), as: UTF8.self)
            rest = rest.dropFirst(size + 1)
        }
        return texts
    }

    nonisolated private static func put(_ data: Data, at path: String, in root: URL) -> Bool {
        let url = root.appending(path: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    nonisolated private static func commitTime(_ ref: String, in root: URL) -> Int {
        Int(git(["log", "-1", "--format=%ct", ref], in: root)?.out.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
    }

    nonisolated private static let signInAgain = "GitHub refused the sign-in. Connect GitHub again in Settings > Sync."

    /// Git's words for a sign-in GitHub did not take.
    nonisolated static func refused(_ error: String) -> Bool {
        let error = error.lowercased()
        return ["authentication", "403", "could not read username"].contains { error.contains($0) }
    }

    /// A commit's subject from `git status --porcelain`'s lines.
    nonisolated static func message(_ changes: [String]) -> String {
        let notes = changes.map { String($0.dropFirst(3)) }.filter { $0.hasSuffix(".md") }
        if notes.count == 1 {
            let title = ((notes[0] as NSString).lastPathComponent as NSString).deletingPathExtension
            let kind = (changes.first { $0.hasSuffix(notes[0]) } ?? "").prefix(2)
            return (kind.contains("?") || kind.contains("A") ? "Add " : kind.contains("D") ? "Delete " : "Update ") + title
        }
        return notes.isEmpty ? "Update \(changes.count) files" : "Update \(notes.count) notes"
    }

    /// Points the vault at `repo` (a Git repository made first if it is not
    /// one yet, on the repository's default branch) and backs up at once.
    func connect(_ repo: GitHubRepoRef, branch: String) async throws {
        guard let root else { throw GitHubError.other("Open a vault first.") }
        let url = Self.url(of: repo)
        let failure: String? = await Task.detached {
            if !FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path) {
                guard Self.git(["init", "-q", "-b", branch], in: root)?.code == 0 else { return "Git could not start a repository in this vault." }
            }
            let has = Self.git(["remote", "get-url", "origin"], in: root)?.code == 0
            let set = Self.git(has ? ["remote", "set-url", "origin", url] : ["remote", "add", "origin", url], in: root)
            return set?.code == 0 ? nil : "Git could not set the repository."
        }.value
        if let failure { throw GitHubError.other(failure) }
        remote = url
        Self.enabled = true
        state = .idle
        await cycle()
    }

    /// The environment that sends `token` to GitHub, and nowhere else.
    nonisolated static func auth(_ token: String) -> [String: String] {
        ["GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "http.https://github.com/.extraheader",
         "GIT_CONFIG_VALUE_0": "AUTHORIZATION: basic " + Data("x-access-token:\(token)".utf8).base64EncodedString()]
    }

    nonisolated static func url(of repo: GitHubRepoRef) -> String { "https://github.com/\(repo.owner)/\(repo.name).git" }

    struct Result: Sendable { let code: Int32; let out: String; let err: String }

    /// The arguments that let a Mac with no Git identity yet still commit
    /// and merge, as Kore; none when the user has one.
    nonisolated static func identity(in root: URL) -> [String] {
        let named = !(git(["config", "user.email"], in: root)?.out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return named ? [] : ["-c", "user.name=Kore", "-c", "user.email=kore@users.noreply.github.com"]
    }

    /// One git command, no prompts, killed after `timeout` seconds.
    nonisolated static func git(_ args: [String], in root: URL, env: [String: String] = [:], timeout: TimeInterval = 20) -> Result? {
        runGit(args, in: root, env: env, timeout: timeout).map {
            Result(code: $0.code, out: String(decoding: $0.out, as: UTF8.self), err: String(decoding: $0.err, as: UTF8.self))
        }
    }

    /// `git`, with the output as bytes (a blob may not be text), and `input`
    /// for the commands that read theirs.
    nonisolated private static func runGit(_ args: [String], in root: URL, env: [String: String] = [:], input: Data? = nil, timeout: TimeInterval = 20) -> (code: Int32, out: Data, err: Data)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = args
        process.currentDirectoryURL = root
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GIT_ASKPASS"] = "/usr/bin/true"
        environment.merge(env) { _, new in new }
        process.environment = environment
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        // A file, not a pipe: git answers before it has read it all, and one
        // that quits early would take the app down with it (SIGPIPE).
        let given = FileManager.default.temporaryDirectory.appending(path: "kore-git-\(UUID().uuidString)")
        defer { if input != nil { try? FileManager.default.removeItem(at: given) } }
        if let input {
            guard (try? input.write(to: given)) != nil, let handle = try? FileHandle(forReadingFrom: given) else { return nil }
            process.standardInput = handle
        }
        guard (try? process.run()) != nil else { return nil }
        let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let output = out.fileHandleForReading.readDataToEndOfFile()
        let error = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()
        // A git command killed for time reads as unreachable.
        if process.terminationReason == .uncaughtSignal { return nil }
        return (process.terminationStatus, output, error)
    }
}
