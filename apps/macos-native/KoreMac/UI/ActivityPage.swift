import SwiftUI

// Activity (activity-screen.tsx, packages/core/src/sync/activity.ts and
// undo.ts): every change in the vault's Git history, grouped into sittings
// (one author's run of work) and days, newest first. Agents are named by
// their `Kore-Agent` trailer; a note opens its history at that change, and
// a sitting can be undone, keeping what was written in its notes since.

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
            ActivitySitting(id: run[0].commit, author: run[0].author, start: run.last!.time, end: run[0].time,
                            commits: run.map(\.commit), notes: netChanges(run))
        }
    }

    /// Each note a run (newest first) touched, once, with what the run did
    /// to it from end to end: a note edited and then renamed is one renamed
    /// note, one deleted and made again is one edited note.
    private static func netChanges(_ run: [ActivityCommit]) -> [SittingNote] {
        var notes: [SittingNote] = []
        /// Which note a path stood for, at the point of the run reached.
        var known: [String: Int] = [:]
        for commit in run {
            // Looked up before any of the commit's own renames count.
            let before = known
            for file in commit.files {
                guard let index = before[file.path] else {
                    known[file.oldPath ?? file.path] = notes.count
                    notes.append(SittingNote(path: file.path, kind: file.kind, oldPath: file.oldPath, commit: commit.commit))
                    continue
                }
                switch (file.kind, notes[index].kind) {
                case (.modified, _), (.added, .deleted), (.deleted, .deleted): break
                case (.added, _):
                    notes[index].kind = .added
                    notes[index].oldPath = nil
                case (.deleted, _):
                    // There before the run too, under the name it has here.
                    notes[index].kind = file.path == notes[index].path ? .modified : .renamed
                    notes[index].oldPath = file.path == notes[index].path ? nil : file.path
                case (.renamed, .deleted):
                    // Gone in the end: what was there is the note at its old name.
                    notes[index] = SittingNote(path: file.oldPath ?? file.path, kind: .deleted, oldPath: nil, commit: notes[index].commit)
                case (.renamed, _):
                    let back = file.oldPath == notes[index].path
                    notes[index].kind = back ? .modified : .renamed
                    notes[index].oldPath = back ? nil : file.oldPath
                }
                if let old = file.oldPath {
                    if known[file.path] == index { known[file.path] = nil }
                    known[old] = index
                }
            }
        }
        // A note rewritten while only its letter case changed: Git lists it
        // as one gone and one new, but on APFS the two are one file.
        for gone in notes where gone.kind == .deleted {
            guard let index = notes.firstIndex(where: { $0.kind == .added && $0.path != gone.path && $0.path.lowercased() == gone.path.lowercased() }) else { continue }
            notes[index].kind = .renamed
            notes[index].oldPath = gone.path
            notes.removeAll { $0 == gone }
        }
        return notes
    }

    // MARK: Undo

    /// What one note goes back to: the file it lives in now and the text it
    /// has there (nil: no file), and what undoing does.
    struct Step: Sendable {
        let path: String
        let now: String?
        /// Lines written in it since, which stay.
        let stayed: Int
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

        /// `text` is what the note should hold, nil when it should go.
        init(path: String, restorePath: String, now: String?, text: String?, stayed: Int) {
            self.path = path
            self.now = now
            self.stayed = stayed
            action = switch text {
            case nil: .remove
            case let text? where restorePath == path: .rewrite(text)
            case let text? where restorePath.compare(path, options: .caseInsensitive) == .orderedSame: .renameBack(to: restorePath, text)
            case let text?: .moveBack(to: restorePath, text)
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

    /// A note an undo leaves as it is, and why.
    struct LeftNote: Sendable, Equatable {
        let path: String
        let reason: String
    }

    struct UndoPlan: Sendable {
        var steps: [Step] = []
        var left: [LeftNote] = []
    }

    /// The plan to take the sitting out of its notes by NoteUndo's rule:
    /// what was written since stays. A note that rule can't take apart, not
    /// a note, unreadable, or renamed from a name another note has now is
    /// left as it is; the others still go back.
    static func plan(_ sitting: ActivitySitting, root: URL) -> UndoPlan {
        var plan = UndoPlan()
        guard let oldest = sitting.commits.last else { return plan }
        for note in sitting.notes {
            func leave(_ reason: String, at path: String? = nil) { plan.left.append(LeftNote(path: path ?? note.path, reason: reason)) }
            guard VaultPath.isNote(note.path) else { leave("not a note"); continue }
            let now: String?
            switch Disk.read(note.path, root: root) {
            case .unreadable: leave("couldn’t be read"); continue
            case .missing: now = nil
            case .text(let text): now = text
            }
            let after = note.kind == .deleted ? nil : NoteGit.git(["show", "\(note.commit):\(note.path)"], in: root)
            let restorePath = note.kind == .renamed ? (note.oldPath ?? note.path) : note.path
            let before = note.kind == .added ? nil : NoteGit.git(["show", "\(oldest)^:\(restorePath)"], in: root)
            if (before == nil && note.kind != .added) || (after == nil && note.kind != .deleted) { leave("no earlier version"); continue }
            let undo = NoteUndo.plan([NoteUndo.Edit(before: before, after: after)], now: now)
            if let why = undo.left { leave(why.words); continue }
            let text: String?
            switch undo.change {
            // Already as it was, but for its name.
            case .none where restorePath == note.path: continue
            case .none: text = now
            case .write(let restored): text = restored
            case .remove: text = nil
            }
            let step = Step(path: note.path, restorePath: restorePath, now: now, text: text, stayed: undo.stayed)
            // A note made again at the old name since the rename: putting the
            // renamed one back would overwrite it.
            if case .moveBack(let target, let text) = step.action, !Disk.read(target, root: root).isFree(for: text) {
                leave("a note is there again", at: target); continue
            }
            plan.steps.append(step)
        }
        return plan
    }

    /// What running a plan did: the notes written back, the files moved to
    /// the trash, the old spellings of notes renamed back, and the notes it
    /// could not take back after all.
    struct UndoOutcome: Sendable {
        var restored: [String] = []
        var removed: [String] = []
        /// What is no longer at its path: the removed files and the renamed ones.
        var departures: [Departure] = []
        /// Lines written since in the notes that went back, which stay.
        var stayed = 0
        var left: [LeftNote] = []
    }

    /// Runs a plan, checking each note again just before it is touched. A
    /// file is trashed only once the note it gives way to is back. A note
    /// that fails is left and named; the others still go back.
    static func apply(_ steps: [Step], in vault: Vault) -> UndoOutcome {
        var outcome = UndoOutcome()
        for step in steps {
            if let left = run(step, in: vault, &outcome) { outcome.left.append(left) } else { outcome.stayed += step.stayed }
        }
        return outcome
    }

    /// One step; the note it left as it is, if it did.
    private static func run(_ step: Step, in vault: Vault, _ outcome: inout UndoOutcome) -> LeftNote? {
        func restored(_ path: String) {
            Vault.wrote(vault.url(for: path))
            outcome.restored.append(path)
        }
        guard Disk.read(step.path, root: vault.root).holds(step.now) else {
            return LeftNote(path: step.path, reason: "changed while undoing")
        }
        do {
            switch step.action {
            case .remove:
                break
            case .rewrite(let text):
                try write(text, to: vault.url(for: step.path), new: step.now == nil)
                restored(step.path)
            case .renameBack(let target, let text):
                try renameBack(step.path, to: target, text, in: vault)
                restored(target)
                outcome.departures.append(Departure(path: step.path, movedTo: target))
            case .moveBack(let target, let text):
                let there = Disk.read(target, root: vault.root)
                guard there.isFree(for: text) else { return LeftNote(path: target, reason: "a note is there again") }
                if there == .missing { try write(text, to: vault.url(for: target), new: true) }
                restored(target)
            }
        } catch {
            let at = switch step.action {
            case .renameBack(let target, _), .moveBack(let target, _): target
            case .remove, .rewrite: step.path
            }
            return LeftNote(path: at, reason: "couldn’t be written")
        }
        switch step.action {
        case .remove, .moveBack:
            let target: String? = if case .moveBack(let target, _) = step.action { target } else { nil }
            guard (try? vault.trash(step.path)) != nil else {
                return LeftNote(path: step.path, reason: "couldn’t be moved to the trash")
            }
            outcome.removed.append(step.path)
            outcome.departures.append(Departure(path: step.path, movedTo: target))
        case .rewrite, .renameBack:
            break
        }
        return nil
    }

    /// A `new` note never goes over a file made at that name meanwhile.
    private static func write(_ text: String, to url: URL, new: Bool) throws {
        guard new else { return try text.write(to: url, atomically: true, encoding: .utf8) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .withoutOverwriting)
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
        PageScroll {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle("Activity").frame(height: MacTokens.pageBar)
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
            .onPointer { hovering = $0 }
        }

        static let label: [ActivityFile.Kind: String] = [.added: "added", .modified: "edited", .deleted: "deleted", .renamed: "renamed"]
    }
}

/// Confirm, then take the sitting out of its notes, keeping what was written
/// since. Notes that could not go back are named before it closes.
private struct UndoSittingDialog: View {
    let sitting: ActivitySitting
    let done: () async -> Void
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @Environment(\.koreDismiss) private var dismiss
    @State private var busy = false
    /// What an undo that left notes as they are has to say.
    @State private var result: (words: String, left: [ActivityLog.LeftNote])?

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            Text("Undo \(sitting.author.label)’s changes?").font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
            if let result {
                Text(result.words)
                    .accessibilityIdentifier("activity.undo.left")
                    .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(result.left, id: \.path) { note in
                    HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                        Text(((note.path as NSString).lastPathComponent as NSString).deletingPathExtension)
                            .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text).lineLimit(1)
                        Text(note.reason).font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted)
                    }
                }
            } else {
                Text("This puts back \(sitting.notes.count == 1 ? "1 note" : "\(sitting.notes.count) notes") as they were before. What was written since stays. The undo shows up here as your own change, so you can undo it too.")
                    .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: MacTokens.space2) {
                Spacer()
                SettingsButton(title: result == nil ? "Cancel" : "Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if result == nil {
                    SettingsButton(title: busy ? "Undoing…" : "Undo changes", kind: .primary, disabled: busy) { Task { await run() } }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.top, MacTokens.space2)
        }
        .dialogCard(width: 440)
    }

    private func run() async {
        busy = true
        let vault = store.vault, sitting = sitting
        // Saves under way land first, so the undo sees them.
        for note in sitting.notes { _ = await NoteWrites.shared.settled(vault.url(for: note.path)) }
        let plan = await Task.detached(priority: .userInitiated) { ActivityLog.plan(sitting, root: vault.root) }.value
        // On the main actor: a handful of files, and the vault's write
        // notices go out where their observers expect them.
        let outcome = ActivityLog.apply(plan.steps, in: vault)
        for path in outcome.restored { store.noteChangedOnDisk(path) }
        for left in outcome.departures { store.noteRemovedOnDisk(left.path) }
        session.apply(await store.gone(among: outcome.departures))
        await done()
        busy = false
        let left = plan.left + outcome.left
        let undone = outcome.restored.isEmpty && outcome.removed.isEmpty ? "Nothing was undone." : NoteUndo.words(stayed: outcome.stayed)
        if left.isEmpty {
            session.notify(plan.steps.isEmpty ? "These notes are already as they were" : undone)
            dismiss()
        } else {
            result = ("\(undone) \(left.count == 1 ? "This note was left as it is" : "These notes were left as they are"):", left)
        }
    }
}
