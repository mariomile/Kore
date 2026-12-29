import CryptoKit
import Foundation

/// What GitHub sync remembers between cycles: for every file, the blob
/// GitHub and this iPhone last agreed on, and the file's mtime and size when
/// they did (so an unchanged file is never read again). Also the last commit
/// seen, so a cycle where nobody pushed costs one request.
///
/// Kept in Application Support, never in the vault. Losing it is safe: the
/// next cycle treats every file as new on both sides and merges them.
final class GitHubSyncState {
    struct Entry: Codable {
        var blob: String
        /// 0 when the file no longer matches the agreed blob, or may not (`FileDate`): it is read and hashed next time.
        var modifiedMs: Int64
        var size: Int
        var mode: String
    }

    private struct Index: Codable {
        var head: String?
        var tree: String?
        var files: [String: Entry] = [:]
        var lastSyncedAt: Double?
    }

    private let file: URL
    private var index: Index
    private var dirty = false

    init(for link: GitHubLink, vault: URL) {
        let folder = Self.folder(for: link, vault: vault)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("index.json")
        index = (try? JSONDecoder().decode(Index.self, from: Data(contentsOf: file))) ?? Index()
    }

    static func folder(for link: GitHubLink, vault: URL) -> URL {
        root.appendingPathComponent(digest("\(vault.standardizedFileURL.path)|\(link.repo.fullName)@\(link.branch)"), isDirectory: true)
    }

    var head: String? { index.head }
    var tree: String? { index.tree }
    var files: [String: Entry] { index.files }
    var count: Int { index.files.count }
    var lastSyncedAt: Date? { index.lastSyncedAt.map { Date(timeIntervalSince1970: $0) } }

    func set(_ path: String, _ entry: Entry) {
        index.files[path] = entry
        dirty = true
    }

    func forget(_ path: String) {
        guard index.files.removeValue(forKey: path) != nil else { return }
        dirty = true
    }

    /// A cycle that ended: GitHub's newest commit, which this iPhone now matches.
    func arrived(head: String, tree: String) {
        index.head = head
        index.tree = tree
        index.lastSyncedAt = Date().timeIntervalSince1970
        dirty = true
    }

    /// Writes the record when it changed. False when it could not be
    /// written: it stays dirty, so the next save tries again.
    @discardableResult
    func save() -> Bool {
        SyncStateFile.save(index, to: file, dirty: &dirty, label: "GitHub")
    }

    static func eraseAll() {
        try? FileManager.default.removeItem(at: root)
    }

    private static let root = URL.applicationSupportDirectory
        .appendingPathComponent("KoreGitHub", isDirectory: true)

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Two-way sync between the iPhone's vault and a GitHub repository, over the
/// REST API (the Mac and the Tauri iPhone run git itself over the same repo).
/// Per file, with the last agreed blob as the base of a three-way compare:
///
/// - **Only one side changed:** the change goes to the other.
/// - **Both changed a note:** merged line by line with `NoteMerge`; same-line
///   clashes keep both versions. A file that is not text keeps the GitHub
///   copy, and this iPhone's copy stays beside it (never lose writing). A
///   note whose agreed text can't be downloaded now waits for the next sync.
/// - **Deleted on one side, edited on the other:** the edit wins.
/// - **No mass deletions:** a cycle that would delete many files, here or in
///   GitHub, waits for the user's yes (`isMassDeletion`, the Mac's rule).
/// - What git does not track stays off GitHub: Kore's `.kore/` runtime folder
///   (but its `proposals/`), Finder and editor leftovers. The vault's
///   `.trash/` stays on this iPhone, so a delete here is undone from here.
///
/// One `sync` at a time (the caller makes sure).
actor GitHubSyncEngine {
    enum Paused: Equatable, Sendable {
        case incoming(deleted: Int, tracked: Int)
        case outgoing(deleted: Int, tracked: Int)
    }

    /// What one cycle left to say.
    struct Outcome: Sendable {
        var paused: Paused?
        /// Files over the size cap, which stay on this iPhone.
        var tooLarge: [String] = []
        /// Why a merge was left for the next sync, the other files done.
        var waiting: GitHubError?
    }

    /// A file this iPhone does not upload: the phone holds a file in memory
    /// to base64 it, and GitHub's own limit is 100 MB.
    static let maxFileBytes = 25 * 1024 * 1024
    private static let maxRounds = 3
    private static let parallel = 6
    private static let treeBatch = 500
    private static let saveEvery = 25

    private let link: GitHubLink
    private let vault: Vault
    private let state: GitHubSyncState
    /// The repository with a token that works now, asked at every sync.
    private let connect: @Sendable () async throws -> any GitHubGitData
    private var api: any GitHubGitData = GitHubAPI(token: "")
    private var confirmed = false
    private var changed = Set<String>(), removed = Set<String>()

    init(link: GitHubLink, vault: Vault, connect: @escaping @Sendable () async throws -> any GitHubGitData = GitHubSyncEngine.signedIn) {
        self.link = link
        self.vault = vault
        self.connect = connect
        state = GitHubSyncState(for: link, vault: vault.root)
    }

    @Sendable static func signedIn() async throws -> any GitHubGitData {
        guard let token = try await GitHubAuth.shared.token() else {
            throw GitHubError.auth("GitHub sign-in expired. Connect GitHub again.")
        }
        return GitHubAPI(token: token)
    }

    var lastSyncedAt: Date? { state.lastSyncedAt }

    func takeDiskChanges() -> (changed: [String], removed: [String]) {
        defer { changed = []; removed = [] }
        return (Array(changed.subtracting(removed)), Array(removed))
    }

    /// Pull what changed in the repository, push what changed here.
    func sync(confirmDeletions: Bool, step: @Sendable (SyncStep) -> Void) async throws -> Outcome {
        confirmed = confirmDeletions
        defer {
            confirmed = false
            state.save()
        }
        step(.preparing)
        api = try await connect()
        for _ in 0..<Self.maxRounds {
            step(.downloading)
            var remote = try await fetchRemote()
            if remote.head == nil {
                try await api.startRepo(link.repo, file: ".gitignore", contents: Self.defaultIgnore)
                remote = try await fetchRemote()
            }
            guard let head = remote.head, let tree = remote.tree else { throw GitHubError.other("GitHub has no commit to sync with.") }
            // A vault folder that is unavailable lists nothing: never read as every file deleted.
            guard (try? FileManager.default.contentsOfDirectory(atPath: vault.root.path)) != nil else {
                throw GitHubError.other("The vault's folder isn't available right now. Nothing was synced.")
            }
            let (local, tooLarge, unreadable) = scan()
            var plan = makePlan(remote: remote.files, local: local, leaving: unreadable)

            if !confirmed, Self.isMassDeletion(plan.incomingDeletes) {
                return Outcome(paused: .incoming(deleted: plan.incomingDeletes, tracked: max(state.count, remote.files.count)), tooLarge: tooLarge)
            }
            step(.merging)
            try await apply(&plan, remote: remote.files)

            step(.uploading)
            if !confirmed, Self.isMassDeletion(plan.deletes.count) {
                return Outcome(paused: .outgoing(deleted: plan.deletes.count, tracked: max(state.count, remote.files.count)), tooLarge: tooLarge)
            }
            guard !plan.uploads.isEmpty || !plan.deletes.isEmpty else {
                if plan.waiting == nil { state.arrived(head: head, tree: tree) }
                return Outcome(tooLarge: tooLarge, waiting: plan.waiting)
            }
            if try await push(plan, remote: remote, head: head, tree: tree) { return Outcome(tooLarge: tooLarge, waiting: plan.waiting) }
            // Another device pushed first: take its changes in and go again.
        }
        throw GitHubError.rejected("The repository kept changing while syncing. Kore will try again.")
    }

    // MARK: Remote

    private struct Remote {
        var head: String?
        var tree: String?
        var files: [String: GitHubSyncState.Entry]
    }

    private func fetchRemote() async throws -> Remote {
        guard let head = try await api.head(link) else { return Remote(head: nil, tree: nil, files: [:]) }
        if head == state.head, let tree = state.tree { return Remote(head: head, tree: tree, files: state.files) }
        let tree = try await api.commitTree(link, commit: head)
        var files: [String: GitHubSyncState.Entry] = [:]
        let listing = try await api.tree(link, sha: tree, recursive: true)
        if listing.truncated == true {
            try await walk(sha: tree, prefix: "", into: &files)
        } else {
            for entry in listing.tree { add(entry, to: &files) }
        }
        return Remote(head: head, tree: tree, files: files)
    }

    /// A repository too big for one listing: one folder at a time.
    private func walk(sha: String, prefix: String, into files: inout [String: GitHubSyncState.Entry]) async throws {
        let listing = try await api.tree(link, sha: sha, recursive: false)
        for entry in listing.tree {
            if entry.type == "tree" {
                try await walk(sha: entry.sha, prefix: prefix + entry.path + "/", into: &files)
            } else {
                add(GitHubAPI.TreeEntry(path: prefix + entry.path, mode: entry.mode, type: entry.type, sha: entry.sha, size: entry.size), to: &files)
            }
        }
    }

    /// Plain files only: no symlinks or submodules, and nothing git would not track.
    private func add(_ entry: GitHubAPI.TreeEntry, to files: inout [String: GitHubSyncState.Entry]) {
        guard entry.type == "blob", entry.mode != "120000", Self.isSynced(entry.path) else { return }
        files[entry.path] = .init(blob: entry.sha, modifiedMs: 0, size: entry.size ?? 0, mode: entry.mode)
    }

    // MARK: Local

    private struct Local {
        var blob: String
        var modifiedMs: Int64
        var size: Int
    }

    /// Every file under the vault that would be synced, hashed only when its
    /// mtime or size moved since it was last agreed.
    private func scan() -> (files: [String: Local], tooLarge: [String], unreadable: Set<String>) {
        var found: [String: Local] = [:]
        var tooLarge: [String] = []
        var unreadable = Set<String>()
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey, .isDirectoryKey]
        guard let walker = FileManager.default.enumerator(at: vault.root, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants]) else { return ([:], [], []) }
        let rootPath = vault.root.standardizedFileURL.path
        for case let url as URL in walker {
            let path = VaultPath.of(url, under: rootPath)
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isDirectory == true {
                if !Self.entersFolder(path) { walker.skipDescendants() }
                continue
            }
            // A file iOS evicted to iCloud (`.Name.md.icloud`) is still the
            // user's: its real path is kept, never pushed as a deletion, and
            // the placeholder itself never travels.
            if values.isRegularFile == true, let logical = Vault.evictedName(url.lastPathComponent) {
                let folder = (path as NSString).deletingLastPathComponent
                unreadable.insert(folder.isEmpty ? logical : folder + "/" + logical)
                try? FileManager.default.startDownloadingUbiquitousItem(at: url.deletingLastPathComponent().appendingPathComponent(logical))
                continue
            }
            guard values.isRegularFile == true, Self.isSynced(path) else { continue }
            let size = values.fileSize ?? 0
            if size > Self.maxFileBytes {
                tooLarge.append(path)
                unreadable.insert(path) // kept here, and never mistaken for a deleted file
                continue
            }
            let modified = values.contentModificationDate ?? .distantPast, kept = FileDate.kept(modified)
            if let known = state.files[path], FileDate.isKept(known.modifiedMs, modified), known.size == size {
                found[path] = Local(blob: known.blob, modifiedMs: known.modifiedMs, size: size)
            } else if let data = try? Data(contentsOf: url) {
                found[path] = Local(blob: GitHubAPI.blobSha(data), modifiedMs: kept, size: data.count)
            } else {
                unreadable.insert(path)
            }
        }
        return (found, tooLarge, unreadable)
    }

    // MARK: Plan

    private struct Plan {
        /// `seen`: the blob the scan found here, nil for no file.
        var downloads: [(path: String, seen: String?, entry: GitHubSyncState.Entry)] = []
        var removals: [String] = []
        var merges: [(path: String, base: String?, theirs: GitHubSyncState.Entry)] = []
        var uploads: [(path: String, mode: String)] = []
        var deletes: [String] = []
        /// Files whose state entry only needs to follow the disk.
        var agreed: [(path: String, blob: String, local: Local, mode: String)] = []
        /// A merge was left for the next sync: this one did not arrive at
        /// GitHub's commit, so that one reads its files again. The first error.
        var waiting: GitHubError?

        var incomingDeletes: Int { removals.count }
    }

    private func makePlan(remote: [String: GitHubSyncState.Entry], local: [String: Local], leaving: Set<String>) -> Plan {
        var plan = Plan()
        var paths = Set(remote.keys).union(local.keys)
        paths.formUnion(state.files.keys)
        paths.subtract(leaving)
        for path in paths.sorted() {
            let base = state.files[path]?.blob
            let mine = local[path]?.blob
            let theirs = remote[path]?.blob
            if mine == theirs {
                if let mine, let here = local[path] { plan.agreed.append((path, mine, here, remote[path]?.mode ?? "100644")) } else { state.forget(path) }
            } else if base == theirs {
                // Only this iPhone changed it, deleted it, or made it.
                if mine == nil { plan.deletes.append(path) } else { plan.uploads.append((path, remote[path]?.mode ?? state.files[path]?.mode ?? "100644")) }
            } else if base == mine {
                // Only GitHub did.
                if let entry = remote[path] { plan.downloads.append((path, mine, entry)) } else { plan.removals.append(path) }
            } else if mine == nil {
                // Deleted here, edited there: their writing wins.
                if let entry = remote[path] { plan.downloads.append((path, nil, entry)) }
            } else if let entry = remote[path] {
                plan.merges.append((path, base, entry))
            } else {
                // Edited here, deleted there: it stays, and goes back up.
                plan.uploads.append((path, state.files[path]?.mode ?? "100644"))
            }
        }
        return plan
    }

    // MARK: Apply what came from GitHub

    private func apply(_ plan: inout Plan, remote: [String: GitHubSyncState.Entry]) async throws {
        for item in plan.agreed {
            state.set(item.path, .init(blob: item.blob, modifiedMs: item.local.modifiedMs, size: item.local.size, mode: item.mode))
        }
        for path in plan.removals {
            try vault.deciding(path) {
                let now = bytes(at: path)
                if let now, let known = state.files[path], GitHubAPI.blobSha(now) != known.blob {
                    // Edited here since the scan: it stays, and goes back up.
                    plan.uploads.append((path, known.mode))
                } else {
                    try remove(path, holding: now)
                    state.forget(path)
                }
            }
        }
        var finished = 0
        let (api, link) = (self.api, self.link)
        try await forEachParallel(plan.downloads) { item in
            let data = try await api.blob(link, sha: item.entry.blob)
            return (item, data)
        } each: { item, data in
            try vault.deciding(item.path) {
                let now = bytes(at: item.path)
                if let now, GitHubAPI.blobSha(now) != item.seen {
                    // Written here while the file was on its way: both sides changed it now.
                    plan.merges.append((item.path, item.seen, item.entry))
                } else {
                    try write(data, to: item.path, over: now, blob: item.entry.blob, mode: item.entry.mode)
                }
            }
            finished += 1
            if finished % Self.saveEvery == 0 { state.save() }
        }
        for merge in plan.merges {
            let base: String?
            do { base = try await agreedText(merge.path, merge.base) } catch let error as GitHubError {
                plan.waiting = plan.waiting ?? error
                continue
            }
            if let upload = try await merged(merge.path, base: base, theirs: merge.theirs) { plan.uploads.append(upload) }
        }
        state.save()
    }

    /// What the file at `path` holds now, nil for no file.
    private func bytes(at path: String) -> Data? { try? Data(contentsOf: vault.url(for: path)) }

    /// The text both sides of a note started from; nil when there is none.
    private func agreedText(_ path: String, _ blob: String?) async throws -> String? {
        guard let blob, Self.isText(path) else { return nil }
        do { return String(data: try await api.blob(link, sha: blob), encoding: .utf8) } catch GitHubError.missing { return nil }
    }

    /// Both sides changed a file. Returns the upload when the result differs from GitHub's copy.
    private func merged(_ path: String, base: String?, theirs: GitHubSyncState.Entry) async throws -> (path: String, mode: String)? {
        let theirData = try await api.blob(link, sha: theirs.blob)
        // Everything is here: the file is read only now, and written over what it held then.
        return try vault.deciding(path) { try mergeAlone(path, base: base, theirData: theirData, theirs: theirs) }
    }

    private func mergeAlone(_ path: String, base: String?, theirData: Data, theirs: GitHubSyncState.Entry) throws -> (path: String, mode: String)? {
        let url = vault.url(for: path)
        let mine = try Data(contentsOf: url)
        if Self.isText(path), let ours = String(data: mine, encoding: .utf8), let incoming = String(data: theirData, encoding: .utf8) {
            // Nil when a side already carries conflict markers: both versions
            // stay in the note, one after the other. Never a copy file for a note.
            let result = if let base { NoteMerge.keepBoth(base: base, ours: ours, theirs: incoming, newer: .theirs) } else { NoteMerge.union(ours: ours, theirs: incoming, newer: .theirs) }
            if NoteMerge.same(result, incoming) {
                try write(theirData, to: path, over: mine, blob: theirs.blob, mode: theirs.mode)
                return nil
            }
            if !NoteMerge.same(result, ours) { try Vault.put(Data(result.utf8), at: url, over: mine) }
        } else {
            // Not text, as Tauri's git merge: this iPhone's file stays in
            // place and GitHub's lands beside it as "name (conflict).ext".
            let copy = ConflictCopy.place(for: theirData, beside: path, in: vault.root)
            try write(theirData, to: copy, over: bytes(at: copy), blob: theirs.blob, mode: theirs.mode)
        }
        changed.insert(path)
        removed.remove(path)
        // GitHub's copy is the base now; the file differs from it, so the next scan sends it.
        state.set(path, .init(blob: theirs.blob, modifiedMs: 0, size: theirs.size, mode: theirs.mode))
        return (path, theirs.mode)
    }

    private func write(_ data: Data, to path: String, over known: Data?, blob: String, mode: String) throws {
        try Vault.put(data, at: vault.url(for: path), over: known)
        state.set(path, .init(blob: blob, modifiedMs: 0, size: data.count, mode: mode))
        removed.remove(path)
        changed.insert(path)
    }

    /// A deletion on GitHub: a note goes to the vault's trash, where it can still be got back.
    private func remove(_ path: String, holding known: Data?) throws {
        guard FileManager.default.fileExists(atPath: vault.url(for: path).path) else { return }
        let trashed = try vault.trash(path) { (try? Data(contentsOf: $0)) == known }
        if !path.hasSuffix(".md") { try FileManager.default.removeItem(at: vault.url(for: trashed)) }
        removed.insert(path)
    }

    // MARK: Push

    /// One commit with every upload and deletion. False: another device pushed first.
    private func push(_ plan: Plan, remote: Remote, head: String, tree: String) async throws -> Bool {
        // What goes up is what the file holds now; its mtime is read first, so a
        // later edit shows as a change.
        var sent: [String: GitHubSyncState.Entry] = [:]
        var edits: [GitHubAPI.TreeEdit] = []
        let (api, link, vault) = (self.api, self.link, self.vault)
        let known = Set(remote.files.values.map(\.blob))
        let uploads = plan.uploads.filter { FileManager.default.fileExists(atPath: vault.url(for: $0.path).path) }
        let deletes = plan.deletes
        // Each upload comes back as its finished Entry: the macOS 26 compiler
        // crashes (ClosureLifetimeFixup) on the tuple-shaped version.
        try await forEachParallel(uploads) { item in
            let url = vault.url(for: item.path)
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            let kept = values?.contentModificationDate.map { FileDate.kept($0) } ?? 0
            let data = try Data(contentsOf: url)
            let sha = GitHubAPI.blobSha(data)
            if !known.contains(sha) { _ = try await api.createBlob(link, data) }
            return (item, GitHubSyncState.Entry(blob: sha, modifiedMs: kept, size: data.count, mode: item.mode))
        } each: { item, entry in
            sent[item.path] = entry
            edits.append(.init(path: item.path, mode: item.mode, sha: entry.blob))
        }
        for path in deletes { edits.append(.init(path: path, mode: "100644", sha: nil)) }

        var base = tree
        for start in stride(from: 0, to: edits.count, by: Self.treeBatch) {
            base = try await api.createTree(link, base: base, edits: Array(edits[start..<min(start + Self.treeBatch, edits.count)]))
        }
        let commit = try await api.createCommit(link, message: "Update notes", tree: base, parent: head)
        guard try await api.moveBranch(link, to: commit) == .moved else { return false }
        for (path, entry) in sent { state.set(path, entry) }
        for path in deletes { state.forget(path) }
        if plan.waiting == nil { state.arrived(head: commit, tree: base) }
        return true
    }

    /// Runs `work` on the items a few at a time and hands each result to `each`, in order of arrival.
    private func forEachParallel<Item: Sendable, Output: Sendable>(
        _ items: [Item],
        _ work: @escaping @Sendable (Item) async throws -> (Item, Output),
        each: (Item, Output) throws -> Void
    ) async throws {
        try await withThrowingTaskGroup(of: (Item, Output).self) { group in
            var next = 0
            func launch() {
                guard next < items.count else { return }
                let item = items[next]
                next += 1
                group.addTask { try await work(item) }
            }
            for _ in 0..<min(Self.parallel, items.count) { launch() }
            while let (item, output) = try await group.next() {
                try each(item, output)
                launch()
            }
        }
    }

    // MARK: Rules shared with the Mac

    /// Kore's mass-deletion rule (sync/mass-deletion.ts), the one Kore Cloud uses.
    static func isMassDeletion(_ deleted: Int) -> Bool { CloudSyncEngine.isMassDeletion(deleted) }

    /// A folder worth looking into: not git's own, Kore's runtime folder (its
    /// `proposals/` apart) or this vault's trash.
    private static func entersFolder(_ path: String) -> Bool {
        if path == ".git" || path == ".trash" || path.hasPrefix(".git/") || path.hasPrefix(".trash/") { return false }
        if path == ".kore" { return true }
        return !path.hasPrefix(".kore/") || path == ".kore/proposals" || path.hasPrefix(".kore/proposals/")
    }

    /// What Kore's git commits (`is_committable` and the default `.gitignore`).
    static func isSynced(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return false }
        if parts[0] == ".git" || parts[0] == ".trash" { return false }
        if parts[0] == ".kore" { return parts.count > 2 && parts[1] == "proposals" }
        let name = parts.last!
        if name == ".DS_Store" || name.hasPrefix("._") || ["Thumbs.db", "ehthumbs.db", "Desktop.ini"].contains(name) { return false }
        return !(name.hasSuffix(".swp") || name.hasSuffix(".swo") || name.hasSuffix("~"))
    }

    /// Files whose text is merged line by line.
    private static func isText(_ path: String) -> Bool {
        ["md", "txt", "canvas", "json", "css", "csv"].contains((path as NSString).pathExtension.lowercased())
    }

    /// The `.gitignore` a new Kore repository starts with (graph_gitignore.rs).
    static let defaultIgnore = """
    # Kore local index + caches (rebuildable; never committed), agent proposals excepted
    /.kore/*
    !/.kore/proposals/

    # macOS Finder metadata
    .DS_Store
    ._*

    # Windows Explorer metadata
    Thumbs.db
    ehthumbs.db
    Desktop.ini

    # Editor swap and backup files
    *.swp
    *.swo
    *~

    """
}
