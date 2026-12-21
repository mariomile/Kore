import Foundation
import Observation

/// Git backup, the Kore app's GitHub sync on the Mac (packages/core/src/sync/
/// engine.ts): a vault that is a Git repository with a remote is committed a
/// minute after the last save and pushed. Other devices' commits come in
/// with a merge that never drops a side (Tauri's git/merge.rs): a note both
/// changed is merged the way Kore merges notes, or keeps git's markers for
/// review; an edit beats a deletion; a file both changed keeps the other
/// copy beside it. The cycle stops before a merge or a commit would delete
/// a large part of the vault.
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
    private var timer: Timer?
    private var busy = false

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
            MainActor.assumeIsolated { GitBackup.shared.soon(delay: 0) }
        }
        timer?.tolerance = 60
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
        let token = (try? await GitHubAuth.shared.token()) ?? Self.token()
        let outcome = await Task.detached { Self.run(root: root, token: token, allowDeletions: allowDeletions) }.value
        busy = false
        switch outcome {
        case .ok: state = .idle; lastBackup = Date()
        case .offline(let why): state = .offline(why)
        case .paused(let why): state = .paused(why)
        case .failed(let why): state = .failed(why)
        }
    }

    enum Outcome: Sendable, Equatable { case ok, offline(String), paused(String), failed(String) }

    nonisolated static func run(root: URL, token: String?, allowDeletions: Bool) -> Outcome {
        guard let status = git(["status", "--porcelain", "-z"], in: root) else { return .failed("Git could not read this vault.") }
        // A Mac with no Git identity yet still commits and merges, as Kore.
        let named = !(git(["config", "user.email"], in: root)?.out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let identity = named ? [] : ["-c", "user.name=Kore", "-c", "user.email=kore@users.noreply.github.com"]
        let changes = status.out.split(separator: "\0").map(String.init).filter { $0.count > 3 }
        if !changes.isEmpty {
            let deleted = changes.filter { $0.hasPrefix(" D") || $0.hasPrefix("D ") }.count
            let tracked = git(["ls-files"], in: root)?.out.split(separator: "\n").count ?? 0
            if !allowDeletions, deleted > 20, Double(deleted) > Double(tracked) * 0.1 {
                return .paused("\(deleted) notes are gone from this Mac. Backup paused so GitHub keeps them.")
            }
            guard git(["add", "-A"], in: root) != nil else { return .failed("Git could not stage the changes.") }
            let message = Self.message(changes)
            guard let commit = git(identity + ["commit", "-q", "-m", message], in: root), commit.code == 0 else { return .failed("Git could not commit.") }
        }
        let auth = token.map { ["GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "http.https://github.com/.extraheader",
                                "GIT_CONFIG_VALUE_0": "AUTHORIZATION: basic " + Data("x-access-token:\($0)".utf8).base64EncodedString()] } ?? [:]
        guard let fetch = git(["fetch", "-q", "origin"], in: root, env: auth, timeout: 60), fetch.code == 0 else {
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
            let before = git(["rev-parse", "HEAD"], in: root)?.out.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let merge = git(identity + ["merge", "-q", "--no-edit", "--allow-unrelated-histories", "@{u}"], in: root)
            if merge?.code != 0, !settleConflicts(root: root, identity: identity) {
                _ = git(["merge", "--abort"], in: root)
                return .failed("Changes from GitHub could not be merged. Nothing was changed here.")
            }
            let gone = git(["diff", "--diff-filter=D", "--name-only", before, "HEAD"], in: root)?.out.split(separator: "\n").count ?? 0
            let tracked = git(["ls-files"], in: root)?.out.split(separator: "\n").count ?? 0
            if !allowDeletions, gone > 20, Double(gone) > Double(tracked + gone) * 0.1 {
                // Only this merge is undone: everything was committed first.
                _ = git(["reset", "-q", "--hard", before], in: root)
                return .paused("GitHub's copy would delete \(gone) notes here. Backup paused so nothing is lost.")
            }
        }
        let pushArgs = upstream?.isEmpty == false ? ["push", "-q"] : ["push", "-q", "-u", "origin", "HEAD"]
        guard let push = git(pushArgs, in: root, env: auth, timeout: 120) else { return .offline("GitHub is out of reach.") }
        if push.code != 0 {
            let error = push.err.lowercased()
            if error.contains("authentication") || error.contains("403") || error.contains("could not read username") {
                return .failed("GitHub refused the sign-in. Connect GitHub again in Settings > Sync.")
            }
            return .failed(push.err.split(separator: "\n").first.map(String.init) ?? "GitHub refused the push.")
        }
        return .ok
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
                    let copy = freeConflictCopyPath(path, in: root)
                    guard put(mine, at: path, in: root), put(other, at: copy, in: root),
                          git(["add", "--", path, copy], in: root)?.code == 0 else { return false }
                    continue
                }
                let base = sides[1].flatMap { blob($0, in: root) } ?? Data()
                let text = { (data: Data) in String(decoding: data, as: UTF8.self) }
                let settled: Data
                if CloudSyncEngine.isNotePath(path), let merged = NoteMerge.merge(base: text(base), ours: text(mine), theirs: text(other), newer: newer) {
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

    /// `name (conflict).ext` beside `path` (Tauri's conflict_copy_path);
    /// from the second, `name (conflict 2).ext`.
    nonisolated static func conflictCopyPath(_ path: String, number: Int = 1) -> String {
        let folder = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        let ext = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
        let mark = number == 1 ? "(conflict)" : "(conflict \(number))"
        let copy = ext.isEmpty || stem.isEmpty ? "\(name) \(mark)" : "\(stem) \(mark).\(ext)"
        return folder.isEmpty ? copy : folder + "/" + copy
    }

    /// `conflictCopyPath`, or `name (conflict 2).ext` and on while one is
    /// already there: an earlier clash's copy is never written over.
    nonisolated private static func freeConflictCopyPath(_ path: String, in root: URL) -> String {
        var number = 1
        while FileManager.default.fileExists(atPath: root.appending(path: conflictCopyPath(path, number: number)).path) { number += 1 }
        return conflictCopyPath(path, number: number)
    }

    /// Git's own test: a NUL byte in the first 8,000 bytes.
    nonisolated private static func isBinary(_ data: Data) -> Bool { data.prefix(8000).contains(0) }

    nonisolated private static func blob(_ id: String, in root: URL) -> Data? {
        guard let read = runGit(["cat-file", "blob", id], in: root), read.code == 0 else { return nil }
        return read.out
    }

    nonisolated private static func put(_ data: Data, at path: String, in root: URL) -> Bool {
        let url = root.appending(path: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    nonisolated private static func commitTime(_ ref: String, in root: URL) -> Int {
        Int(git(["log", "-1", "--format=%ct", ref], in: root)?.out.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
    }

    nonisolated private static func message(_ changes: [String]) -> String {
        let notes = changes.map { String($0.dropFirst(3)) }.filter { $0.hasSuffix(".md") }
        if notes.count == 1 {
            let title = ((notes[0] as NSString).lastPathComponent as NSString).deletingPathExtension
            return (changes[0].hasPrefix("??") ? "Add " : changes[0].contains("D") ? "Delete " : "Update ") + title
        }
        return notes.isEmpty ? "Update \(changes.count) files" : "Update \(notes.count) notes"
    }

    /// The Kore app's GitHub sign-in: a token, or an app token still valid
    /// (the Kore app refreshes the expiring kind when it next runs).
    nonisolated static func token() -> String? {
        guard let raw = Keychain.string("github-auth"), let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if json["kind"] as? String == "pat" { return json["token"] as? String }
        if let access = json["accessToken"] as? String, let expires = json["expiresAt"] as? Double,
           expires > Date().timeIntervalSince1970 * 1000 + 60_000 { return access }
        return nil
    }

    /// Points the vault at `repo` (a Git repository made first if it is not
    /// one yet, on the repository's default branch) and backs up at once.
    func connect(_ repo: GitHubRepoRef, branch: String) async throws {
        guard let root else { throw GitHubError.other("Open a vault first.") }
        let url = "https://github.com/\(repo.owner)/\(repo.name).git"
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

    struct Result: Sendable { let code: Int32; let out: String; let err: String }

    /// One git command, no prompts, killed after `timeout` seconds.
    nonisolated static func git(_ args: [String], in root: URL, env: [String: String] = [:], timeout: TimeInterval = 20) -> Result? {
        runGit(args, in: root, env: env, timeout: timeout).map {
            Result(code: $0.code, out: String(decoding: $0.out, as: UTF8.self), err: String(decoding: $0.err, as: UTF8.self))
        }
    }

    /// `git`, with the output as bytes (a blob may not be text).
    nonisolated private static func runGit(_ args: [String], in root: URL, env: [String: String] = [:], timeout: TimeInterval = 20) -> (code: Int32, out: Data, err: Data)? {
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
