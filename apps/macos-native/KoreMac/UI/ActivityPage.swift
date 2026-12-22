import SwiftUI

// Activity (activity-screen.tsx, packages/core/src/sync/activity.ts and
// undo.ts): every change in the vault's Git history, grouped into sittings
// (one author's run of work) and days, newest first. Agents are named by
// their `Kore-Agent` trailer; a note opens its history at that change, and
// a sitting can be undone when nothing touched its notes since.

/// Who made a change.
enum ActivityAuthor: Hashable, Sendable {
    case owner
    case host
    case agent(String)

    var label: String {
        switch self {
        case .owner: "You"
        case .host: "Always-on host"
        case .agent(let name): name
        }
    }

    /// One key per writer, spelled loosely ("Knowledge curator" and
    /// "knowledge-curator" are one), as activityAuthorKey.
    var key: String {
        switch self {
        case .owner: "owner"
        case .host: "host"
        case .agent(let name):
            "agent:" + name.lowercased().replacingOccurrences(of: #"[-_.\s]+"#, with: " ", options: .regularExpression)
        }
    }
}

struct ActivityFile: Sendable, Hashable {
    enum Kind: String, Sendable { case added, modified, deleted, renamed }
    let path: String
    let kind: Kind
    var oldPath: String?
}

struct ActivityCommit: Sendable {
    let commit: String
    let time: Date
    let author: ActivityAuthor
    let files: [ActivityFile]
}

/// A note a sitting touched, with its net change across the sitting.
struct SittingNote: Sendable, Hashable, Identifiable {
    let path: String
    var kind: ActivityFile.Kind
    var oldPath: String?
    /// The newest commit in the sitting that touched the note.
    let commit: String
    var id: String { path }
}

struct ActivitySitting: Sendable, Identifiable {
    /// The newest commit: stable while older pages load.
    let id: String
    let author: ActivityAuthor
    let start: Date
    let end: Date
    /// Commit ids, newest first.
    let commits: [String]
    let notes: [SittingNote]
}

enum ActivityLog {
    /// Commits further apart than this start a new sitting (SITTING_GAP_MS).
    static let sittingGap: TimeInterval = 30 * 60

    /// One page of the log, newest first, and whether older commits remain;
    /// nil when the vault has no Git history to read.
    static func page(root: URL, skip: Int, limit: Int) -> (commits: [ActivityCommit], read: Int, more: Bool)? {
        guard NoteGit.available else { return nil }
        let field = "%x1f"
        let format = "%x1e%H\(field)%ct\(field)%an\(field)%ae\(field)%(trailers:key=Kore-Agent,valueonly,separator=%x1d)"
        guard let out = NoteGit.git(["log", "-M", "--name-status", "-n", String(limit + 1), "--skip", String(skip),
                                     "--format=\(format)"], in: root) else { return nil }
        let owner = identity(root)
        let entries = out.split(separator: "\u{1e}")
        let more = entries.count > limit
        let read = entries.prefix(limit)
        return (read.compactMap { parse(String($0), owner: owner) }, read.count, more)
    }

    /// The identity the vault's repository commits the owner's work as.
    private static func identity(_ root: URL) -> (name: String, email: String)? {
        guard let name = NoteGit.git(["config", "user.name"], in: root)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let email = NoteGit.git(["config", "user.email"], in: root)?.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return nil }
        return (name, email)
    }

    private static func parse(_ chunk: String, owner: (name: String, email: String)?) -> ActivityCommit? {
        var lines = chunk.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        guard !lines.isEmpty else { return nil }
        let head = lines.removeFirst().split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
        guard head.count >= 4, let seconds = TimeInterval(head[1]) else { return nil }
        let agent = head.count > 4 ? head[4].split(separator: "\u{1d}").first.map { $0.trimmingCharacters(in: .whitespaces) } : nil
        let files = lines.compactMap { line -> ActivityFile? in
            let parts = line.split(separator: "\t").map(String.init)
            guard parts.count >= 2, let status = parts.first?.first else { return nil }
            switch status {
            case "A": return ActivityFile(path: parts[1], kind: .added)
            case "D": return ActivityFile(path: parts[1], kind: .deleted)
            case "R" where parts.count >= 3: return ActivityFile(path: parts[2], kind: .renamed, oldPath: parts[1])
            case "C" where parts.count >= 3: return ActivityFile(path: parts[2], kind: .added)
            default: return ActivityFile(path: parts.last ?? parts[1], kind: .modified)
            }
        }
        // `.kore/` is Kore's own bookkeeping, not a note anyone changed.
        .filter { !$0.path.hasPrefix(".kore/") }
        guard !files.isEmpty else { return nil }
        return ActivityCommit(commit: head[0], time: Date(timeIntervalSince1970: seconds),
                              author: author(name: head[2], email: head[3], agent: agent, owner: owner), files: files)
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

    /// Runs of one author's commits, each within `sittingGap` of the next.
    /// A note keeps the kind of its oldest change when that change made it
    /// (added then edited reads as added), else its newest.
    static func sittings(_ commits: [ActivityCommit]) -> [ActivitySitting] {
        var runs: [[ActivityCommit]] = []
        for commit in commits {
            if let previous = runs.last?.last, previous.author.key == commit.author.key,
               previous.time.timeIntervalSince(commit.time) <= sittingGap {
                runs[runs.count - 1].append(commit)
            } else {
                runs.append([commit])
            }
        }
        return runs.map { run in
            var order: [String] = [], notes: [String: SittingNote] = [:]
            for commit in run {
                for file in commit.files {
                    if var seen = notes[file.path] {
                        if file.kind == .added, seen.kind != .deleted { seen.kind = .added }
                        if file.kind == .renamed { seen.oldPath = file.oldPath }
                        notes[file.path] = seen
                    } else {
                        order.append(file.path)
                        notes[file.path] = SittingNote(path: file.path, kind: file.kind, oldPath: file.oldPath, commit: commit.commit)
                    }
                }
            }
            return ActivitySitting(id: run[0].commit, author: run[0].author, start: run.last!.time, end: run[0].time,
                                   commits: run.map(\.commit), notes: order.compactMap { notes[$0] })
        }
    }

    // MARK: Undo

    /// What one note goes back to: the file it lives in now and the text it
    /// has there (nil: the sitting deleted it), and what undoing does.
    struct Step: Sendable {
        let path: String
        let after: String?
        let action: Action

        enum Action: Sendable, Equatable {
            /// The sitting made the note: it goes to the trash.
            case remove
            /// Its text goes back, at the same path.
            case rewrite(String)
            /// It was renamed only in letter case: on APFS both names are one
            /// file, so it is renamed back with its text, never trashed.
            case renameBack(to: String, String)
            /// It was renamed or moved: the text goes back at the old path,
            /// never over a file there, and only then the new one is trashed.
            case moveBack(to: String, String)
        }

        init(path: String, restorePath: String, before: String?, after: String?) {
            self.path = path
            self.after = after
            action = switch before {
            case nil: .remove
            case let before? where restorePath == path: .rewrite(before)
            case let before? where restorePath.compare(path, options: .caseInsensitive) == .orderedSame: .renameBack(to: restorePath, before)
            case let before?: .moveBack(to: restorePath, before)
            }
        }
    }

    /// What is on disk at `path`: missing, its text, or a file that could
    /// not be read (never taken for missing, so nothing is overwritten).
    enum Disk: Equatable {
        case missing
        case text(String)
        case unreadable

        static func read(_ path: String, root: URL) -> Disk {
            let url = root.appending(path: path)
            guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return .unreadable }
            return .text(text)
        }

        /// Whether `text` can go here: nothing there, or that text already.
        func isFree(for text: String) -> Bool { self == .missing || holds(text) }

        func holds(_ text: String?) -> Bool {
            switch self {
            case .missing: text == nil
            case .text(let now): now == text
            case .unreadable: false
            }
        }
    }

    /// The plan to put the sitting's notes back as they were before it,
    /// all or nothing: a note edited again since, not a note, unreadable, or
    /// a new note where a renamed one would go back blocks it.
    static func plan(_ sitting: ActivitySitting, root: URL) -> Result<[Step], UndoFailure> {
        guard let oldest = sitting.commits.last else { return .success([]) }
        var steps: [Step] = [], conflicts: [(String, String)] = []
        for note in sitting.notes {
            guard VaultPath.isNote(note.path) else { conflicts.append((note.path, "not a note")); continue }
            let now = Disk.read(note.path, root: root)
            if now == .unreadable { conflicts.append((note.path, "couldn’t be read")); continue }
            let after = note.kind == .deleted ? nil : NoteGit.git(["show", "\(note.commit):\(note.path)"], in: root)
            guard now.holds(after) else { conflicts.append((note.path, "edited again since")); continue }
            let restorePath = note.kind == .renamed ? (note.oldPath ?? note.path) : note.path
            let before = note.kind == .added ? nil : NoteGit.git(["show", "\(oldest)^:\(restorePath)"], in: root)
            if before == nil, note.kind != .added { conflicts.append((note.path, "no earlier version")); continue }
            let step = Step(path: note.path, restorePath: restorePath, before: before, after: after)
            // A note made again at the old name since the rename: putting the
            // renamed one back would overwrite it.
            if case .moveBack(let target, let text) = step.action, !Disk.read(target, root: root).isFree(for: text) {
                conflicts.append((target, "a note is there again")); continue
            }
            steps.append(step)
        }
        if !conflicts.isEmpty { return .failure(UndoFailure(conflicts: conflicts)) }
        return .success(steps)
    }

    /// What running a plan did: the notes written back, the files moved to
    /// the trash, the old spellings of notes renamed back, and where it
    /// stopped, if it did.
    struct UndoOutcome: Sendable {
        var restored: [String] = []
        var removed: [String] = []
        var renamedAway: [String] = []
        var stopped: (path: String, reason: String)?
    }

    /// Runs a plan step by step, checking each note again just before it is
    /// touched. A file is trashed only once the note it gives way to is back;
    /// the first failure stops the run, and the outcome says what already
    /// happened so nothing is reported as undone that was not.
    static func apply(_ steps: [Step], in vault: Vault) -> UndoOutcome {
        var outcome = UndoOutcome()
        func restored(_ path: String) {
            Vault.wrote(vault.url(for: path))
            outcome.restored.append(path)
        }
        for step in steps {
            guard Disk.read(step.path, root: vault.root).holds(step.after) else {
                outcome.stopped = (step.path, "changed while undoing"); return outcome
            }
            do {
                switch step.action {
                case .remove:
                    break
                case .rewrite(let text):
                    try text.write(to: vault.url(for: step.path), atomically: true, encoding: .utf8)
                    restored(step.path)
                case .renameBack(let target, let text):
                    try renameBack(step.path, to: target, text, in: vault)
                    restored(target)
                    outcome.renamedAway.append(step.path)
                case .moveBack(let target, let text):
                    let there = Disk.read(target, root: vault.root)
                    guard there.isFree(for: text) else { outcome.stopped = (target, "a note is there again"); return outcome }
                    if there == .missing {
                        try FileManager.default.createDirectory(at: vault.url(for: target).deletingLastPathComponent(), withIntermediateDirectories: true)
                        // Never over a file made at that name meanwhile.
                        try Data(text.utf8).write(to: vault.url(for: target), options: .withoutOverwriting)
                    }
                    restored(target)
                }
            } catch {
                let at = switch step.action {
                case .renameBack(let target, _), .moveBack(let target, _): target
                case .remove, .rewrite: step.path
                }
                outcome.stopped = (at, "couldn’t be written"); return outcome
            }
            switch step.action {
            case .remove where step.after != nil, .moveBack:
                guard (try? vault.trash(step.path)) != nil else {
                    outcome.stopped = (step.path, "couldn’t be moved to the trash"); return outcome
                }
                outcome.removed.append(step.path)
            default:
                break
            }
        }
        return outcome
    }

    /// Writes the old text, then renames the file through a spare name: on
    /// APFS both spellings are one file, which a direct move refuses as
    /// already there.
    private static func renameBack(_ path: String, to target: String, _ text: String, in vault: Vault) throws {
        let files = FileManager.default, current = vault.url(for: path)
        let spare = current.deletingLastPathComponent().appending(path: ".kore-undo-\(UUID().uuidString).md")
        try text.write(to: current, atomically: true, encoding: .utf8)
        try files.moveItem(at: current, to: spare)
        do { try files.moveItem(at: spare, to: vault.url(for: target)) } catch {
            try? files.moveItem(at: spare, to: current)
            throw error
        }
    }

    struct UndoFailure: Error, Sendable {
        let conflicts: [(String, String)]
    }
}

struct ActivityPage: View {
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var commits: [ActivityCommit] = []
    /// Log entries read so far, the next page's skip.
    @State private var read = 0
    @State private var more = false
    @State private var loaded = false
    @State private var noHistory = false
    @State private var loadingMore = false
    @State private var filter: String?
    @State private var undoing: ActivitySitting?

    private static let pageSize = 100
    private static let notesShown = 8

    var body: some View {
        let sittings = ActivityLog.sittings(commits)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle("Activity").frame(height: 56)
                Text("What you and your agents changed in this vault, newest first.")
                    .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textMuted)
                if noHistory {
                    EmptyState(icon: "History", title: "Turn on backup to see activity",
                               detail: "Activity is read from the vault’s backup history: once backup is on, everything you and your agents change is listed here.")
                    HStack {
                        Spacer()
                        SettingsButton(title: "Open backup settings") { session.openSettings(.sync) }
                        Spacer()
                    }
                } else if loaded {
                    content(sittings)
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.leading, NotesTable.inset)
            .padding(.trailing, MacTokens.space6)
            .padding(.vertical, MacTokens.space5)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: store.revision) { await load(reset: true) }
        .koreDialog(item: $undoing) { sitting in
            UndoSittingDialog(sitting: sitting) { await load(reset: true) }
        }
    }

    @ViewBuilder
    private func content(_ sittings: [ActivitySitting]) -> some View {
        let authors = sittings.reduce(into: [ActivityAuthor]()) { seen, sitting in
            if !seen.contains(where: { $0.key == sitting.author.key }) { seen.append(sitting.author) }
        }
        let shown = filter.map { key in sittings.filter { $0.author.key == key } } ?? sittings
        if authors.count > 1 {
            HStack(spacing: 6) {
                chip("Everyone", active: filter == nil) { filter = nil }
                ForEach(authors, id: \.key) { author in
                    chip(author.label, active: filter == author.key) { filter = author.key }
                }
            }
            .padding(.top, MacTokens.space5)
        }
        if shown.isEmpty {
            EmptyState(icon: "History", title: "No changes yet", detail: "The next edit you or an agent makes shows up here.")
        } else {
            let days = Dictionary(grouping: shown) { DateDisplay.calendar.startOfDay(for: $0.end) }
            ForEach(days.keys.sorted(by: >), id: \.self) { day in
                VStack(alignment: .leading, spacing: MacTokens.space2) {
                    Text(DateDisplay.full(day).uppercased())
                        .font(MacTokens.font(MacTokens.text2xs, .medium)).tracking(0.4).foregroundStyle(MacTokens.textMuted)
                    ForEach(days[day] ?? []) { sitting in
                        SittingCard(sitting: sitting, shown: Self.notesShown, open: { session.showHistory(of: $0.path, at: $0.commit) }, undo: { undoing = sitting })
                    }
                }
                .padding(.top, MacTokens.space8)
            }
            if more {
                SettingsButton(title: loadingMore ? "Loading…" : "Load older changes", disabled: loadingMore) {
                    Task { await load(reset: false) }
                }
                .padding(.top, MacTokens.space6)
            }
        }
    }

    private func chip(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(MacTokens.font(MacTokens.textXs, .medium))
                .foregroundStyle(active ? MacTokens.text : MacTokens.textSecondary)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(Capsule().fill(active ? MacTokens.surfaceActive : MacTokens.surfaceApp))
                .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
    }

    private func load(reset: Bool) async {
        let root = store.vault.root
        let skip = reset ? 0 : read
        loadingMore = !reset
        let page = await Task.detached(priority: .utility) { ActivityLog.page(root: root, skip: skip, limit: Self.pageSize) }.value
        loadingMore = false
        loaded = true
        guard let page else { noHistory = true; return }
        noHistory = false
        commits = (reset ? [] : commits) + page.commits
        read = skip + page.read
        more = page.more
    }
}

private struct SittingCard: View {
    let sitting: ActivitySitting
    let shown: Int
    let open: (SittingNote) -> Void
    let undo: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                Text(sitting.author.label).font(MacTokens.font(MacTokens.textSm, .medium))
                    .foregroundStyle(isAgent ? MacTokens.accent : MacTokens.text)
                Text(times).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).monospacedDigit()
                Spacer(minLength: MacTokens.space2)
                Text(sitting.notes.count == 1 ? "1 note" : "\(sitting.notes.count) notes")
                    .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                SettingsButton(title: "Undo", kind: .link, action: undo)
                    .help("Undo \(sitting.author.label)’s changes")
            }
            .padding(.bottom, 2)
            ForEach(sitting.notes.prefix(shown)) { note in
                NoteLine(note: note) { open(note) }
            }
            if sitting.notes.count > shown {
                Text("and \(sitting.notes.count - shown) more").font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted)
                    .padding(.horizontal, 6)
            }
        }
        .padding(.horizontal, MacTokens.space3)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceApp))
    }

    private var isAgent: Bool { if case .agent = sitting.author { true } else { false } }

    private var times: String {
        let start = DateDisplay.time(sitting.start), end = DateDisplay.time(sitting.end)
        return start == end ? start : "\(start) – \(end)"
    }

    private struct NoteLine: View {
        let note: SittingNote
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                    Text(((note.path as NSString).lastPathComponent as NSString).deletingPathExtension)
                        .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
                    Text(Self.label[note.kind] ?? "").font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 6)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .onHover { hovering = $0 }
        }

        static let label: [ActivityFile.Kind: String] = [.added: "added", .modified: "edited", .deleted: "deleted", .renamed: "renamed"]
    }
}

/// Confirm, then put the sitting's notes back as they were before it. When
/// any note blocks it, nothing is written and the dialog names those notes.
private struct UndoSittingDialog: View {
    let sitting: ActivitySitting
    let done: () async -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.koreDismiss) private var dismiss
    @State private var busy = false
    @State private var conflicts: [(String, String)]?
    /// Where a run stopped, why, and how many changes it had already made.
    @State private var stopped: (path: String, reason: String, done: Int)?

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            Text("Undo \(sitting.author.label)’s changes?").font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
            if let stopped {
                Text(stopped.done == 0 ? "Nothing was undone." : "The undo stopped partway: \(stopped.done == 1 ? "1 note was" : "\(stopped.done) notes were") already undone, the rest are as they were.")
                    .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("activity.undo.stopped")
                HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                    Text(((stopped.path as NSString).lastPathComponent as NSString).deletingPathExtension)
                        .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text).lineLimit(1)
                    Text(stopped.reason).font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted)
                }
            } else if let conflicts {
                Text("Nothing was undone. These notes changed again after \(sitting.author.label)’s edits, so undoing would lose newer work:")
                    .accessibilityIdentifier("activity.undo.conflicts")
                    .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(conflicts, id: \.0) { path, reason in
                    HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                        Text(((path as NSString).lastPathComponent as NSString).deletingPathExtension)
                            .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text).lineLimit(1)
                        Text(reason).font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted)
                    }
                }
            } else {
                Text("This puts back \(sitting.notes.count == 1 ? "1 note" : "\(sitting.notes.count) notes") as they were before. The undo shows up here as your own change, so you can undo it too.")
                    .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: MacTokens.space2) {
                Spacer()
                SettingsButton(title: conflicts == nil && stopped == nil ? "Cancel" : "Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if conflicts == nil, stopped == nil {
                    SettingsButton(title: busy ? "Undoing…" : "Undo changes", kind: .primary, disabled: busy) { Task { await run() } }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.top, MacTokens.space2)
        }
        .padding(MacTokens.space6)
        .frame(width: 440)
    }

    private func run() async {
        busy = true
        let vault = store.vault, sitting = sitting
        let plan = await Task.detached(priority: .userInitiated) { ActivityLog.plan(sitting, root: vault.root) }.value
        switch plan {
        case .failure(let failure):
            conflicts = failure.conflicts
        case .success(let steps):
            // On the main actor: a handful of files, and the vault's write
            // notices go out where their observers expect them.
            let outcome = ActivityLog.apply(steps, in: vault)
            for path in outcome.restored { store.noteChangedOnDisk(path) }
            for path in outcome.removed + outcome.renamedAway { store.noteRemovedOnDisk(path) }
            await done()
            if let stopped = outcome.stopped {
                self.stopped = (stopped.path, stopped.reason, Set(outcome.restored + outcome.removed).count)
            } else {
                dismiss()
            }
        }
        busy = false
    }
}
