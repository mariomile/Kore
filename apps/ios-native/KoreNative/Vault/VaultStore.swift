import Foundation
import Observation
import WidgetKit

/// The app's single source of state: the vault and its note list. Disk work
/// runs off the main thread; the main thread only swaps in finished arrays.
@MainActor
@Observable
final class VaultStore {
    private(set) var notes: [NoteSummary] = [] { didSet { typeCounts = nil; byPath = nil; notesVersion &+= 1 } }
    /// Each note's index in `notes` by path, built on first ask after a change.
    @ObservationIgnored private var byPath: [String: Int]?

    /// The listed note at `path`, without a scan of the whole list: views
    /// ask it in every draw (a tab's title, the open note's rail).
    func note(at path: String) -> NoteSummary? {
        // Read through the observed list, so the caller redraws when it changes.
        let notes = self.notes
        let index = byPath ?? Dictionary(notes.enumerated().map { ($1.path, $0) }, uniquingKeysWith: { first, _ in first })
        byPath = index
        return index[path].map { notes[$0] }
    }
    /// Bumped on every change to `notes`: lists derived from it (a sorted,
    /// filtered page) key their cache on this instead of redoing the work
    /// on every draw.
    private(set) var notesVersion = 0
    /// Bumped on every change to `tasks` or `completedTasks`, for the same caches.
    private(set) var tasksVersion = 0
    private(set) var loaded = false
    /// How far the first read of the vault is, while there is one (Tauri #975).
    private(set) var firstRead: FirstReadProgress?
    /// The first read's progress while it is worth showing, else nil.
    var firstReadShown: FirstReadProgress? { loaded ? nil : firstRead.flatMap { $0.shown ? $0 : nil } }
    /// The vault folder could not be read (moved, offline, no permission):
    /// All notes says so and offers Try again, as Kore's does.
    private(set) var loadFailed = false
    private(set) var source: Vault.ListSource = .walk
    /// The vault's types (`tags/<name>.md` marked `kore: tag`), by name.
    var types: [NoteType] = []
    /// Each note's frontmatter tags, folded: its types are the typed ones.
    var noteTags: [String: [String]] = [:] { didSet { typeCounts = nil } }
    /// How many notes carry each type, counted once per change of the list.
    @ObservationIgnored var typeCounts: [String: Int]?
    /// The folders and types pinned on the Notes home (`.kore.json`).
    var pins: [VaultPin] = []
    /// When this device last opened each note (Tauri's `kore.noteOpens`):
    /// what the "Last opened" sort reads. A per-device view memory, so it
    /// lives in the app's defaults per vault and follows renames.
    private(set) var opens: [String: Date] = [:]

    @ObservationIgnored let vault: Vault
    /// The `VaultEntry.id` this store shows: Kore Cloud is paired with one vault.
    @ObservationIgnored let vaultID: String
    @ObservationIgnored private(set) lazy var daily = DailyLayout.load(root: vault.root)

    /// Reads the daily folder and format again, after Settings changed them.
    func reloadDaily() { daily = DailyLayout.load(root: vault.root); undated = nil; revision += 1 }

    /// The notes that are not daily notes (All notes, the graph), worked out
    /// once per change of the list: each test parses a file name.
    var undatedNotes: [NoteSummary] {
        if let undated, undated.version == notesVersion { return undated.notes }
        let daily = self.daily
        let found = notes.filter { daily.date(of: $0.path) == nil }
        undated = (notesVersion, found)
        return found
    }
    @ObservationIgnored private var undated: (version: Int, notes: [NoteSummary])?
    /// Bumped on every save, so day dots and rows that read the disk refresh.
    private(set) var revision = 0
    /// Bumped only when a save changed a note's tags or its links: tag counts
    /// and backlinks follow these, so typing never rescans the vault.
    private(set) var tagsRevision = 0
    private(set) var linksRevision = 0
    /// Without an index: tag -> notes, read once, then kept by each save.
    @ObservationIgnored private var tagMap: [String: Set<String>]?
    @ObservationIgnored private var tagMapRead = false
    @ObservationIgnored private var savedLinks: [String: Set<String>] = [:]
    /// Without an index: link target -> notes linking to it, read once.
    @ObservationIgnored private var linkMap: [String: Set<String>]?
    @ObservationIgnored private var linkMapRead = false
    /// Called after every change to the vault made in this app, with the paths
    /// it wrote or removed: Kore Cloud pushes just those. Nil when a change
    /// covers more than can be named (a folder moved, an import): sync then
    /// looks at the whole vault.
    @ObservationIgnored var onLocalChange: (@MainActor ([String]?) -> Void)?

    init(vault: Vault, id: String) {
        self.vault = vault
        vaultID = id
        let stored = Self.opensDefaults.dictionary(forKey: opensKey) as? [String: Double] ?? [:]
        opens = stored.mapValues { Date(timeIntervalSince1970: $0) }
    }

    private var opensKey: String { "kore.noteOpens.\(vaultID)" }
    /// Their own defaults: a write to the standard ones wakes every
    /// `@AppStorage` view, and opening a note redrew the Tasks screen and
    /// the Notes home under it.
    private static let opensDefaults = UserDefaults(suiteName: "app.kore.native.opens") ?? .standard
    /// Notes remembered per vault; the least recently opened go first.
    private static let opensLimit = 1000

    /// Remember that `path` was just opened.
    func recordOpen(_ path: String, at now: Date = Date()) {
        var next = opens
        next[path] = now
        if next.count > Self.opensLimit {
            next.sorted { $0.value < $1.value }.prefix(next.count - Self.opensLimit).forEach { next[$0.key] = nil }
        }
        saveOpens(next)
    }

    private func saveOpens(_ next: [String: Date]) {
        opens = next
        Self.opensDefaults.set(next.mapValues(\.timeIntervalSince1970), forKey: opensKey)
    }

    func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: vault.url(for: path).path)
    }

    func load() async {
        Perf.shared.begin("list_load")
        let vault = self.vault
        AgentInk.shared.open(vault.root)
        #if DEBUG
        if let i = ProcessInfo.processInfo.arguments.firstIndex(of: "-KoreAgentInkSeed"), i + 1 < ProcessInfo.processInfo.arguments.count {
            AgentInk.shared.seed(from: ProcessInfo.processInfo.arguments[i + 1], vault: vault)
        }
        #endif
        let result = await Task.detached(priority: .utility) { [weak self] in
            vault.listNotes { progress in Task { @MainActor in self?.heard(progress) } }
        }.value
        notes = result.notes
        source = result.source
        forgetTagsAndLinks()
        loadFailed = result.notes.isEmpty && (try? FileManager.default.contentsOfDirectory(atPath: vault.root.path)) == nil
        loaded = true
        firstRead = nil
        let listed = result.notes
        Task.detached(priority: .background) { await NoteSearchIndex.refresh(with: listed, root: vault.root) }
        Perf.shared.end("list_load")
        print("[kore-native] list_count \(result.notes.count) source=\(result.source.rawValue)")
        await loadOrganization()
    }

    /// A paced tick of the first read; a later read (the list is already
    /// there) stays quiet, as Tauri's refresh pass does.
    private func heard(_ progress: FirstReadProgress) {
        guard !loaded else { return }
        firstRead = progress
    }

    /// Full-text results for the current query; nil while there is no query.
    private(set) var searchResults: [NoteSummary]?
    /// True when the results come ranked from the index, false when they are
    /// a plain filter of the list (a vault without `.kore/index.sqlite`).
    private(set) var searchIsRanked = true
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    /// Nil without `.kore/index.sqlite`.
    @ObservationIgnored private lazy var index = SearchIndex(root: vault.root)

    /// Searches the index off the main thread. A new keystroke stops the
    /// query in flight inside SQLite, so queries never queue up behind each
    /// other. Under three letters there is nothing worth ranking yet: the
    /// in-memory filter answers instantly instead.
    func search(_ query: String, chips: SearchFilters = SearchFilters()) {
        searchTask?.cancel()
        index?.cancel()
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { searchResults = nil; return }
        // Operators (`#tag`, `path:`, quotes…) always go through the index.
        guard index != nil && q.count >= 3 || ParsedSearchQuery.parse(q).adding(chips).filtered else {
            searchIsRanked = false
            searchResults = filtered(q)
            return
        }
        // Straight away: a newer keystroke interrupts this query in SQLite.
        searchTask = Task {
            Perf.shared.begin("search")
            let found = await lookup(q, chips: chips)
            guard !Task.isCancelled else { return }
            searchIsRanked = found.ranked
            searchResults = found.notes
            Perf.shared.end("search")
        }
    }

    /// One search, without touching `searchResults`: the All notes list and
    /// the global search sheet each run their own. Ranked from the index;
    /// the plain in-memory filter when there is none.
    func lookup(_ query: String, chips: SearchFilters = SearchFilters()) async -> (notes: [NoteSummary], ranked: Bool) {
        let q = query.trimmingCharacters(in: .whitespaces)
        let parsed = ParsedSearchQuery.parse(q).adding(chips)
        if parsed.filtered {
            if let index {
                let found = await Task.detached(priority: .userInitiated) { index.filtered(parsed) }.value
                if let found { return (found, true) }
            }
            return (await filteredWithoutIndex(parsed), false)
        }
        guard let index, q.count >= 3 else { return (filtered(q), false) }
        let found = await Task.detached(priority: .userInitiated) { index.search(q) }.value
        return (found ?? filtered(q), found != nil)
    }

    /// Stops the query running in the index (a new keystroke made it stale).
    func cancelSearch() { index?.cancel() }

    func filtered(_ query: String) -> [NoteSummary] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return notes }
        return notes.filter { $0.matches(q) }
    }

    // MARK: Tasks

    /// Open tasks across the vault; nil until the first load.
    private(set) var tasks: [TaskItem]? { didSet { tasksVersion &+= 1 } }
    /// The last task scan threw: Tasks says so and offers Try again.
    private(set) var tasksFailed = false
    /// Notes written by this app since launch: the index does not know their
    /// tasks yet, so they are read from disk.
    @ObservationIgnored private var written: Set<String> = []

    func loadTasks() async {
        Perf.shared.begin("tasks_load")
        let vault = self.vault, fresh = written, listed = tasks
        // A scan that found what is already listed changes nothing: Tasks
        // reloads each time it comes on screen, and a new array would regroup
        // every view on the main thread for the same tasks. The comparison
        // runs off the main thread too.
        enum Scan: Sendable { case failed, same, found([TaskItem]) }
        let scan = await Task.detached(priority: .userInitiated) { () -> Scan in
            guard let found = try? vault.scanTasks(fresh: fresh) else { return .failed }
            return found == listed ? .same : .found(found)
        }.value
        Perf.shared.end("tasks_load")
        // The list on screen stays when a later scan fails; the error shows
        // only where there is no list yet.
        // Set only on a change: an observed write redraws Tasks even when equal.
        let failed: Bool = if case .failed = scan { true } else { false }
        if tasksFailed != failed { tasksFailed = failed }
        guard case .found(let loaded) = scan else { return }
        tasks = loaded
        await TaskReminders.reschedule(loaded)
    }

    /// Ticks the task in its file. False when the line moved or vanished
    /// under us (the list then reloads from disk).
    func toggle(_ task: TaskItem) async -> Bool {
        let vault = self.vault
        return await write(task) { _ = try vault.toggleTask(task) }
    }

    /// Runs a change to a task's note off the main thread. False when the
    /// line moved under us (the list then reloads from disk). Told to the
    /// open editor and every list as any write made here is.
    private func write(_ task: TaskItem, _ change: @escaping @Sendable () throws -> Void) async -> Bool {
        let ok = await Task.detached(priority: .userInitiated) { (try? change()) != nil }.value
        guard ok else {
            written.insert(task.notePath)
            await loadTasks()
            return false
        }
        wrote(task.notePath)
        return true
    }

    /// A write made here to `path`: the open editor and the lists pick it up
    /// the way they pick up a Shortcut's write.
    private func wrote(_ path: String) {
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        noteChanged(path)
    }

    /// Ticked tasks for the Done view; nil until first asked for.
    private(set) var completedTasks: [TaskItem]? { didSet { tasksVersion &+= 1 } }

    func loadCompletedTasks() async {
        let vault = self.vault
        let listed = completedTasks
        let done = await Task.detached(priority: .userInitiated) { () -> [TaskItem]? in
            let found = vault.completedTasks()
            return found == listed ? nil : found
        }.value
        if let done { completedTasks = done }
    }

    /// New words, due date and time, or priority for a task. False when the line moved under us.
    func updateTask(_ task: TaskItem, text: String, due: Date?, time: String?, priority: Int) async -> Bool {
        let vault = self.vault
        return await write(task) { _ = try vault.updateTask(task, text: text, due: due, time: time, priority: priority) }
    }

    /// The task's line made a plain bullet.
    func convertTaskToBullet(_ task: TaskItem) async -> Bool {
        let vault = self.vault
        return await write(task) { _ = try vault.convertTaskToBullet(task) }
    }

    func removeTask(_ task: TaskItem) async -> Bool {
        let vault = self.vault
        return await write(task) { _ = try vault.removeTask(task) }
    }

    /// A new task at the end of `path`.
    func addTask(words: String, due: Date?, time: String?, priority: Int, to path: String) async -> Bool {
        let vault = self.vault
        let ok = await Task.detached(priority: .userInitiated) { (try? vault.addTask(words: words, due: due, time: time, priority: priority, to: path)) != nil }.value
        if ok { wrote(path) }
        return ok
    }

    /// A block of lines moved to `day`'s daily note (born from its template
    /// when there is none). Returns the note's path, nil when the write failed.
    func moveBlock(_ block: String, toDay day: Date) async -> String? {
        let path = daily.path(for: day)
        let vault = self.vault
        let seed = exists(path) ? nil : NoteTemplates.seed(forPath: path, dailyDate: day, vault: vault)
        let ok = await Task.detached(priority: .userInitiated) { (try? vault.appendBlock(block, to: path, seed: seed)) != nil }.value
        guard ok else { return nil }
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        noteChangedOnDisk(path)
        return path
    }

    /// An undone move: the block leaves `path` again.
    func takeBack(_ block: String, from path: String) async {
        let vault = self.vault
        let ok = await Task.detached(priority: .userInitiated) { (try? vault.removeBlock(block, from: path)) == true }.value
        guard ok else { return }
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        noteChangedOnDisk(path)
    }

    /// The row for a task's note, also for daily notes the list leaves out.
    func note(for task: TaskItem) -> NoteSummary {
        notes.first(where: { $0.path == task.notePath })
            ?? NoteSummary(path: task.notePath, title: task.noteTitle, preview: "", modified: task.noteModified, folder: (task.notePath as NSString).deletingLastPathComponent)
    }

    // MARK: Graph

    func backlinks(to note: NoteSummary) async -> [Backlink] {
        Perf.shared.begin("backlinks_load")
        let vault = self.vault
        if !linkMapRead {
            linkMapRead = true
            linkMap = await Task.detached(priority: .userInitiated) { vault.linkMapWithoutIndex() }.value
        }
        let stem = ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
        let among = linkMap.map { map in
            (map[stem.lowercased()] ?? []).union(map[note.title.lowercased()] ?? []).subtracting([note.path])
        }
        let found = await Task.detached(priority: .userInitiated) { vault.backlinks(to: note.path, title: note.title, among: among) }.value
        Perf.shared.end("backlinks_load")
        return found
    }

    /// From the index, or read from the notes when there is none.
    func tags() async -> [TagCount]? {
        Perf.shared.begin("tags_load")
        defer { Perf.shared.end("tags_load") }
        let vault = self.vault
        if !tagMapRead {
            tagMapRead = true
            tagMap = await Task.detached(priority: .userInitiated) { vault.memberTagMapWithoutIndex() }.value
        }
        if let tagMap {
            return tagMap.map { TagCount(tag: $0.key, count: $0.value.count) }.filter { $0.count > 0 }
                .sorted { ($0.count, $1.tag) > ($1.count, $0.tag) }
        }
        return await Task.detached(priority: .userInitiated) { vault.tags() }.value
    }

    /// Notes moved or left: the tag map is read again when next asked.
    private func forgetTagsAndLinks() {
        tagMap = nil
        tagMapRead = false
        linkMap = nil
        linkMapRead = false
        savedLinks = [:]
        tagsRevision += 1
        linksRevision += 1
    }

    /// A saved note's tags and links against what was known: the counts and
    /// backlinks are asked again only when they moved.
    private func trackTagsAndLinks(path: String, text: String) {
        if var map = tagMap {
            let now = Vault.isDatedNote(path) ? [] : Vault.memberTags(of: text)
            let was = Set(map.compactMap { $0.value.contains(path) ? $0.key : nil })
            if now != was {
                for tag in was.subtracting(now) { map[tag]?.remove(path) }
                for tag in now.subtracting(was) { map[tag, default: []].insert(path) }
                tagMap = map
                tagsRevision += 1
            }
        } else {
            tagsRevision += 1
        }
        let links = Vault.linkTargets(text)
        let was = savedLinks[path] ?? Set(linkMap?.compactMap { $0.value.contains(path) ? $0.key : nil } ?? [])
        if was != links {
            savedLinks[path] = links
            if var map = linkMap {
                for target in was.subtracting(links) { map[target]?.remove(path) }
                for target in links.subtracting(was) { map[target, default: []].insert(path) }
                linkMap = map
            }
            linksRevision += 1
        }
    }


    /// Every tag, most used first, for `#query` suggestions: loaded once,
    /// then grown by the tags typed or added in this app.
    @ObservationIgnored private var tagNames: [String]?

    func tagSuggestions(for query: String, limit: Int = 8) -> [String] {
        if tagNames == nil {
            tagNames = []
            Task {
                let vault = self.vault
                tagNames = (await Task.detached(priority: .userInitiated) { vault.tags(members: false) }.value ?? []).map(\.tag)
            }
        }
        let q = query.lowercased()
        let names = tagNames ?? []
        let starts = names.filter { $0.lowercased().hasPrefix(q) }
        let contains = q.isEmpty ? [] : names.filter { !$0.lowercased().hasPrefix(q) && $0.lowercased().contains(q) }
        return Array((starts + contains).prefix(limit))
    }

    func rememberTag(_ tag: String) {
        guard var names = tagNames, !names.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) else { return }
        names.insert(tag, at: 0)
        tagNames = names
    }

    func notes(tagged tag: String) async -> [NoteSummary] {
        let vault = self.vault
        return await Task.detached(priority: .userInitiated) { vault.notes(tagged: tag) }.value
    }

    func setPinned(_ pinned: Bool, note: NoteSummary) async {
        let vault = self.vault
        guard let text = await Task.detached(priority: .userInitiated, operation: { try? vault.setPinned(pinned, path: note.path) }).value else { return }
        didSave(path: note.path, text: text)
    }

    // MARK: File actions (rename, move, delete)

    /// Renames a note and rewrites links to it. Returns its new summary.
    func rename(_ note: NoteSummary, to title: String) async throws -> NoteSummary {
        let vault = self.vault
        let result = try await Task.detached(priority: .userInitiated) { try vault.rename(note.path, to: title) }.value
        replace(note.path, with: result.path)
        result.relinked.forEach(noteChangedOnDisk)
        return notes.first { $0.path == result.path } ?? note
    }

    func move(_ note: NoteSummary, toFolder folder: String) async throws -> NoteSummary {
        let vault = self.vault
        let next = try await Task.detached(priority: .userInitiated) { try vault.move(note.path, toFolder: folder) }.value
        replace(note.path, with: next)
        return notes.first { $0.path == next } ?? note
    }

    /// Moves the note to the vault's trash. Returns where it went, for Undo.
    func trash(_ note: NoteSummary) async throws -> String {
        let vault = self.vault
        let trashed = try await Task.detached(priority: .userInitiated) { try vault.trash(note.path) }.value
        noteRemovedOnDisk(note.path)
        return trashed
    }

    /// A note left the vault (deleted here, or by sync): its row goes.
    func noteRemovedOnDisk(_ path: String) {
        notes.removeAll { $0.path == path }
        revision += 1
        forgetTagsAndLinks()
        Task.detached(priority: .background) { await NoteSearchIndex.remove(path) }
        WidgetCenter.shared.reloadAllTimelines()
        onLocalChange?([path])
    }

    func restore(_ trashed: String, to path: String) async {
        let vault = self.vault
        guard (try? await Task.detached(priority: .userInitiated) { try vault.restore(trashed, to: path) }.value) != nil else { return }
        noteChangedOnDisk(path)
    }

    func folders() async -> [String] {
        let vault = self.vault
        return await Task.detached(priority: .userInitiated) { vault.folders() }.value
    }

    /// Renames or moves a folder: every note row under it follows, and the
    /// notes whose `[[Folder/…]]` links were rewritten refresh.
    func moveFolder(_ folder: String, to destination: String) async throws {
        let vault = self.vault
        let relinked = try await Task.detached(priority: .userInitiated) { try vault.moveFolder(folder, to: destination) }.value
        let prefix = folder + "/"
        var moved: [NoteSummary] = []
        notes = notes.map { note in
            guard note.path.hasPrefix(prefix) else { return note }
            let path = destination + "/" + note.path.dropFirst(prefix.count)
            let next = NoteSummary(path: path, title: note.title, preview: note.preview, modified: note.modified, folder: (path as NSString).deletingLastPathComponent, pinned: note.pinned)
            moved.append(next)
            return next
        }
        noteTags = Dictionary(noteTags.map { key, tags in (key.hasPrefix(prefix) ? destination + "/" + key.dropFirst(prefix.count) : key, tags) }, uniquingKeysWith: { a, _ in a })
        if opens.keys.contains(where: { $0.hasPrefix(prefix) }) {
            saveOpens(Dictionary(opens.map { key, at in (key.hasPrefix(prefix) ? destination + "/" + key.dropFirst(prefix.count) : key, at) }, uniquingKeysWith: max))
        }
        if pins.contains(where: { $0.kind == .folder && ($0.target == folder || $0.target.hasPrefix(prefix)) }) { movePins(under: folder, to: destination) }
        revision += 1
        forgetTagsAndLinks()
        onLocalChange?(nil)
        let gone = prefix
        Task.detached(priority: .background) {
            for note in moved {
                await NoteSearchIndex.remove(gone + note.path.dropFirst(destination.count + 1))
                await NoteSearchIndex.update(note)
            }
        }
        relinked.forEach(noteChangedOnDisk)
    }

    /// Moves a folder and the notes in it to the vault's trash.
    func trashFolder(_ folder: String) async throws {
        let vault = self.vault
        _ = try await Task.detached(priority: .userInitiated) { try vault.trashFolder(folder) }.value
        let prefix = folder + "/"
        let gone = notes.filter { $0.path.hasPrefix(prefix) }.map(\.path)
        notes.removeAll { $0.path.hasPrefix(prefix) }
        revision += 1
        forgetTagsAndLinks()
        onLocalChange?(nil)
        Task.detached(priority: .background) { for path in gone { await NoteSearchIndex.remove(path) } }
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// A file moved: the old row goes, the new one comes in at the top.
    private func replace(_ old: String, with new: String) {
        if let at = opens[old] {
            var next = opens
            next[old] = nil
            next[new] = at
            saveOpens(next)
        }
        notes.removeAll { $0.path == old }
        noteTags[old] = nil
        // Both halves of the move in one push, so Kore Cloud sees a move.
        onLocalChange?([old])
        Task.detached(priority: .background) { await NoteSearchIndex.remove(old) }
        noteChangedOnDisk(new)
    }

    /// Notes for `[[query`: titles that start with it first, then titles and
    /// file names that contain it, most recently changed first within each.
    func suggestions(for query: String, limit: Int = 8) -> [NoteSummary] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return Array(notes.prefix(limit)) }
        var starts: [NoteSummary] = [], contains: [NoteSummary] = []
        for note in notes {
            let starting = { (name: String) in name.range(of: q, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil }
            if starting(note.title) || note.aliases.contains(where: starting) {
                starts.append(note)
                if starts.count == limit { break }
            } else if contains.count < limit, note.title.localizedStandardContains(q) || note.path.localizedStandardContains(q)
                        || note.aliases.contains(where: { $0.localizedStandardContains(q) }) {
                contains.append(note)
            }
        }
        return Array((starts + contains).prefix(limit))
    }

    func newNote(in folder: String = "") -> NoteSummary? {
        guard let path = try? vault.createNote(in: folder) else { return nil }
        let note = NoteSummary(path: path, title: "Untitled", preview: "", modified: Date(), folder: folder)
        notes.insert(note, at: 0)
        onLocalChange?([path])
        return note
    }

    /// The notes of the type `key` and of the tags nested under it.
    func members(of key: String) -> [String] {
        noteTags.filter { $0.value.contains { $0 == key || $0.hasPrefix(key + "/") } }.map(\.key)
    }

    /// A new note of `type`, in its home (or `folder`), already carrying the type.
    /// `values` are fields it starts with (a board lane's, a calendar day's).
    func newNote(of type: NoteType, titled title: String = "Untitled", in folder: String? = nil, values: [String: FrontmatterValue] = [:]) -> NoteSummary? {
        guard let path = try? vault.createNote(of: type, titled: title, in: folder, members: members(of: type.key)) else { return nil }
        if !values.isEmpty, let text = try? vault.read(path) {
            let next = values.keys.sorted().reduce(text) { NoteText.settingProperty($0, key: $1, value: values[$1]) }
            try? next.write(to: vault.url(for: path), atomically: true, encoding: .utf8)
            Vault.wrote(vault.url(for: path))
        }
        let note = NoteSummary(path: path, title: title, preview: "", modified: Date(), folder: (path as NSString).deletingLastPathComponent)
        notes.insert(note, at: 0)
        noteTags[path] = [type.key]
        onLocalChange?([path])
        return note
    }

    /// A note made from a base's view (new-note.ts): in the view's folder,
    /// with the values and tags its filters imply.
    func newNote(titled title: String, in folder: String, values: [String: FrontmatterValue], tags: [String]) -> NoteSummary? {
        guard let path = try? vault.createNote(named: title, in: folder) else { return nil }
        var all = values
        if !tags.isEmpty { all["tags"] = .list(tags) }
        if !all.isEmpty, let text = try? vault.read(path) {
            let next = all.keys.sorted().reduce(text) { NoteText.settingProperty($0, key: $1, value: all[$1]) }
            try? next.write(to: vault.url(for: path), atomically: true, encoding: .utf8)
            Vault.wrote(vault.url(for: path))
        }
        let note = NoteSummary(path: path, title: title, preview: "", modified: Date(), folder: (path as NSString).deletingLastPathComponent)
        notes.insert(note, at: 0)
        if !tags.isEmpty { noteTags[path] = tags.map(NoteType.fold) }
        onLocalChange?([path])
        return note
    }

    /// The note a `[[link]]` names when there is none yet, at Tauri's path.
    func createLinkedNote(_ title: String) -> NoteSummary? {
        guard let path = try? vault.createLinkedNote(titled: title) else { return nil }
        let note = NoteSummary(path: path, title: title, preview: "", modified: Date(), folder: (path as NSString).deletingLastPathComponent)
        notes.insert(note, at: 0)
        onLocalChange?([path])
        return note
    }

    /// A note Kore Cloud kept after it was deleted, written back at `path`
    /// (Recently deleted): a new file, so `base` is empty and nothing is
    /// written over.
    func restoreNote(_ text: String, to path: String) async throws -> NoteSummary {
        let vault = self.vault
        try FileManager.default.createDirectory(at: vault.url(for: path).deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = try await Task.detached(priority: .userInitiated) { try vault.save(text, to: path, base: "") }.value
        didSave(path: path, text: text)
        return notes.first { $0.path == path }
            ?? NoteSummary(path: path, title: "", preview: "", modified: Date(), folder: (path as NSString).deletingLastPathComponent)
    }

    /// What sync wrote, in one step: the rows are read off the main thread and
    /// the list changes once, however many notes came down.
    func notesChangedOnDisk(_ changed: [String], removed: [String]) async {
        let vault = self.vault
        let naming = NoteNaming(byFileName: NoteNaming.namesFilesByTitle(root: vault.root), daily: daily)
        let kinds = NoteKinds(daily: daily, templates: NoteTemplates.Layout.load(root: vault.root).folder)
        let read = await Task.detached(priority: .userInitiated) {
            changed.compactMap { path -> (note: NoteSummary, tags: [String])? in
                guard let text = try? vault.read(path) else { return nil }
                let head = String(text.prefix(4096))
                guard kinds.isNote(path, head: head) else { return nil }
                let fileName = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
                let found = NoteText.summarize(head, fileName: fileName, path: path, naming: naming)
                let modified = (try? vault.url(for: path).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
                var note = NoteSummary(path: path, title: found.title, preview: found.preview, modified: modified, folder: (path as NSString).deletingLastPathComponent, pinned: found.pinned)
                note.aliases = found.aliases
                return (note, Vault.typedTags(head))
            }
        }.value
        let gone = Set(removed).union(changed)
        var next = notes.filter { !gone.contains($0.path) }
        next.append(contentsOf: read.map(\.note))
        next.sort { $0.modified > $1.modified }
        var tags = noteTags
        for path in gone { tags[path] = nil }
        for (note, found) in read { tags[note.path] = found.isEmpty ? nil : found }
        notes = next
        noteTags = tags
        written.formUnion(changed)
        revision += 1
        if gone.contains(where: { $0.hasPrefix("tags/") }) { await reloadTypes() }
        Task.detached(priority: .background) {
            for path in removed { await NoteSearchIndex.remove(path) }
            for (note, _) in read { await NoteSearchIndex.update(note) }
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// A note written outside the editors (a Shortcut): treat it as a save.
    func noteChangedOnDisk(_ path: String) {
        guard let text = try? vault.read(path) else { return }
        didSave(path: path, text: text)
    }

    /// The last saved shape of each note this session saved (see `shape`).
    @ObservationIgnored private var savedShapes: [String: Int] = [:]

    /// What the rest of the app reads from a note besides its words: its
    /// row (title, preview, pin, aliases), its properties, task lines, links and tags.
    private static func shape(_ summary: NoteText.Summary, _ text: String) -> Int {
        var hasher = Hasher()
        hasher.combine(summary.title)
        hasher.combine(summary.preview)
        hasher.combine(summary.pinned)
        hasher.combine(summary.aliases)
        hasher.combine(NoteText.splitFrontmatter(text).0)
        for line in text.split(separator: "\n") where line.contains("[ ]") || line.contains("[x]") || line.contains("[X]") || line.contains("[-]") {
            hasher.combine(line)
        }
        hasher.combine(Vault.linkTargets(text))
        hasher.combine(Vault.memberTags(of: text))
        return hasher.finalize()
    }

    /// After a save: refresh the row and float it to the top, as Kore's list does.
    /// A note born outside the list (a new daily) joins it.
    func didSave(path: String, text: String) {
        onLocalChange?([path])
        written.insert(path)
        let fileName = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let summary = NoteText.summarize(String(text.prefix(4096)), fileName: fileName, path: path, naming: NoteNaming(byFileName: NoteNaming.namesFilesByTitle(root: vault.root), daily: daily))
        // Typing in the note already at the top of the list, with nothing
        // other pages show changed (its row, tasks, links, tags): the list,
        // the task and graph pages and every kept tab stay as they are. Its
        // time moves at most once a minute, the list's own precision.
        let shape = Self.shape(summary, text)
        if savedShapes[path] == shape, let top = notes.first, top.path == path, Date().timeIntervalSince(top.modified) < 60 {
            return
        }
        savedShapes[path] = shape
        revision += 1
        var note = notes.firstIndex(where: { $0.path == path }).map { notes.remove(at: $0) }
            ?? NoteSummary(path: path, title: "", preview: "", modified: Date(), folder: (path as NSString).deletingLastPathComponent)
        note.title = summary.title
        note.preview = summary.preview
        note.pinned = summary.pinned
        note.aliases = summary.aliases
        note.modified = Date()
        notes.insert(note, at: 0)
        noteTagsChanged(path: path, text: text)
        trackTagsAndLinks(path: path, text: text)
        Task.detached(priority: .background) { await NoteSearchIndex.update(note) }
        // Today's tasks may have changed: the widget redraws from the file.
        WidgetCenter.shared.reloadTimelines(ofKind: TodayWidgetKind.name)
    }
}
