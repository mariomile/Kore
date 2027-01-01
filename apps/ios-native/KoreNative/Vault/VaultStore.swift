import Foundation
import Observation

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
    /// The daily notes, newest first. `notes` lists none: a day shows in its
    /// folder and, pinned, on the Pinned shelf.
    private(set) var days: [NoteSummary] = [] { didSet { notesVersion &+= 1 } }
    /// Everything that lives in a folder: the notes, then the days.
    var filed: FlattenSequence<[[NoteSummary]]> { [notes, days].joined() }
    /// What the Pinned shelf lists, notes and days, in its order.
    var pinned: [NoteSummary] { filed.filter(\.pinned).pinnedInOrder }
    /// The day a daily note's path is for, or nil for any other note.
    func dailyDate(of path: String) -> Date? { daily.date(of: path) }
    /// How a pinned row reads: a day by its date and the sun (PinnedNoteGlyph), a note by its title.
    func pinnedRow(_ note: NoteSummary) -> (day: Date?, icon: String, title: String) {
        guard let day = dailyDate(of: note.path) else { return (nil, "Note", note.displayTitle) }
        return (day, "Sun", DatePrefs.dayLabel(day))
    }
    /// Whether the listed note or the day at `path` is pinned; nil for a file no list holds.
    func isPinned(note path: String) -> Bool? {
        note(at: path)?.pinned ?? (daily.day(of: path) == nil ? nil : days.contains { $0.pinned && $0.path == path })
    }
    /// Bumped on every change to `notes` or `days`: lists derived from it (a sorted,
    /// filtered page) key their cache on this instead of redoing the work
    /// on every draw.
    private(set) var notesVersion = 0
    /// Bumped on every change to `tasks` or `completedTasks`, for the same caches.
    private(set) var tasksVersion = 0
    private(set) var loaded = false
    /// The notes two devices edited at once, until someone picks what to keep.
    private(set) var conflicts: [ConflictedNote] = []
    /// Notes renamed differently on two devices, now separate files that
    /// claim one `id`: listed for review beside the conflicts.
    private(set) var duplicateIDs: [DuplicateNoteID] = []
    /// How far the first read of the vault is, while there is one (Tauri #975).
    private(set) var firstRead: FirstReadProgress?
    /// The first read's progress while it is worth showing, else nil.
    var firstReadShown: FirstReadProgress? { loaded ? nil : firstRead.flatMap { $0.shown ? $0 : nil } }
    /// The vault folder could not be read (moved, offline, no permission):
    /// All notes says so and offers Try again, as Kore's does.
    private(set) var loadFailed = false
    /// The vault's types (`tags/<name>.md` marked `kore: tag`), by name.
    var types: [NoteType] = [] { didSet { typeCounts = nil } }
    /// Read at least once: until then a tag with no type is only not known yet.
    var knowsTypes = false
    /// Each note's member tags, folded: its types are the typed ones.
    var noteTags: [String: [String]] = [:] { didSet { typeCounts = nil } }
    /// How many notes carry each type, counted once per change of the list.
    @ObservationIgnored var typeCounts: [String: Int]?
    /// The folders and types pinned on the Notes home (`.kore.json`).
    var pins: [VaultPin] = []
    /// Their writes to that file, one after the other.
    @ObservationIgnored var pinWrites: (turn: Int, last: Task<Void, Never>?) = (0, nil)
    /// The vault's live pages, by the name each gives itself.
    @ObservationIgnored let pages: LivePageShelf
    /// The fields the person hid from the notes' properties.
    var hiddenFields = HiddenNoteFields()
    /// When this device last opened each note (Tauri's `kore.noteOpens`):
    /// what the "Last opened" sort reads. A per-device view memory, so it
    /// lives in the app's defaults per vault and follows renames.
    private(set) var opens: [String: Date] = [:]

    @ObservationIgnored let vault: Vault
    /// The `VaultEntry.id` this store shows: Kore Cloud is paired with one vault.
    @ObservationIgnored let vaultID: String
    /// Where the daily notes and templates are and what names a note.
    @ObservationIgnored private lazy var layout = NoteLayout.load(root: vault.root) { didSet { if layout != oldValue { layoutVersion &+= 1 } } }
    /// Bumped when the daily folder or format changes, for the same caches.
    private(set) var layoutVersion = 0
    var daily: DailyLayout {
        // The layout itself is not observed: this has a view that asks redraw.
        _ = layoutVersion
        return layout.daily
    }

    /// Reads the daily folder and format again, after Settings changed them.
    /// `load` then lists what became a day, or a note.
    func reloadDaily() { layout = NoteLayout.load(root: vault.root); revision += 1 }
    /// Bumped on every save, so day dots and rows that read the disk refresh.
    private(set) var revision = 0
    /// Each type's views drawn small, by its key, and the revision they were
    /// read at (`glances`).
    @ObservationIgnored var glancesRead: [String: (revision: Int, glances: Task<[String: ViewGlance], Never>)] = [:]
    /// Called after every change to the vault made in this app, with the paths
    /// it wrote or removed: Kore Cloud pushes just those. Nil when a change
    /// covers more than can be named (a folder moved, an import): sync then
    /// looks at the whole vault.
    @ObservationIgnored var onLocalChange: (@MainActor ([String]?) -> Void)?

    /// What another device or app took from its path, or may have: the open
    /// pages follow what moved, and on the Mac leave what is gone.
    @ObservationIgnored var onTakenAway: (@MainActor ([Departure]) -> Void)?

    init(vault: Vault, id: String) {
        self.vault = vault
        vaultID = id
        pages = LivePageShelf(root: vault.root, vault: id)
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
        await showStored()
        var asked: Int, listed: [NoteSummary], days: [NoteSummary], layout: NoteLayout, same: Bool
        // Again when the list changed meanwhile: the answer is older than it.
        repeat {
            asked = notesVersion
            let shown = notes, shownDays = self.days
            (listed, days, layout, same) = await Task.detached(priority: .utility) { [weak self] in
                let notes = vault.listNotes { progress in Task { @MainActor in self?.heard(progress) } }
                // After the first read, which finds the daily notes' place.
                let days = vault.days()
                return (notes, days, NoteLayout.load(root: vault.root), notes == shown && days == shownDays)
            }.value
        } while asked != notesVersion
        // Most launches find the list as it was: written again, every page
        // drawn from it sorts, filters and lays out its rows once more.
        if !same {
            notes = listed
            self.days = days
        }
        shapes = [:]
        self.layout = layout
        loadFailed = listed.isEmpty && (try? FileManager.default.contentsOfDirectory(atPath: vault.root.path)) == nil
        loaded = true
        firstRead = nil
        Task.detached(priority: .background) { await NoteSearchIndex.refresh(with: listed, root: vault.root) }
        Perf.shared.end("list_load")
        print("[kore-native] list_count \(listed.count)")
        await loadOrganization()
        await loadConflicts()
    }

    /// Asked again when a note changed meanwhile: the answer is older than it.
    private func loadConflicts() async {
        let vault = self.vault
        while true {
            let asked = revision
            let (found, forks) = await Task.detached(priority: .utility) { (vault.conflictedNotes(), vault.duplicateNoteIds()) }.value
            guard asked == revision else { continue }
            if found != conflicts { conflicts = found }
            if forks != duplicateIDs { duplicateIDs = forks }
            return
        }
    }

    /// The list this vault closed with, at once, as Tauri's list answers
    /// from its index first: `load` then checks the folder behind it. Nothing
    /// before a vault's first listing.
    func showStored() async {
        guard !loaded else { return }
        reloadHiddenFields()
        let vault = self.vault
        guard let (stored, days) = await Task.detached(priority: .userInitiated, operation: { vault.storedNotes().map { ($0, vault.storedDays()) } }).value, !loaded else { return }
        notes = stored
        self.days = days
        loaded = true
    }

    /// A paced tick of the first read; a later read (the list is already
    /// there) stays quiet, as Tauri's refresh pass does.
    private func heard(_ progress: FirstReadProgress) {
        guard !loaded else { return }
        // The release gate fails a launch with an index that shows this.
        if progress.shown, firstRead?.shown != true { Perf.shared.record("first_read_shown", ms: ProcessInfo.msSinceStart()) }
        firstRead = progress
    }

    /// A question a page asks the index: `show` gets what it holds now,
    /// without waiting for notes still being read (a sync that brings many, a
    /// long note just saved), and the full answer after them when that
    /// differs; a failure to read them keeps the first. Never called once the task is cancelled.
    private func answer<Found: Equatable>(_ ask: (_ waits: Bool) async -> Found, show: (Found) -> Void) async {
        let isBehind = vault.index?.isBehind ?? false
        let found = await ask(!isBehind)
        guard !Task.isCancelled else { return }
        show(found)
        guard isBehind, await vault.index?.settled() == true, !Task.isCancelled else { return }
        let settled = await ask(true)
        guard !Task.isCancelled, settled != found else { return }
        show(settled)
    }

    /// One search for a page that shows it, answered as `answer` does.
    func lookup(_ query: String, chips: SearchFilters = SearchFilters(), show: ([NoteSummary]) -> Void) async {
        await answer({ await lookup(query, chips: chips, waits: $0) }, show: show)
    }

    /// One search, off the main thread.
    func lookup(_ query: String, chips: SearchFilters = SearchFilters(), waits: Bool = true) async -> [NoteSummary] {
        await results(of: ParsedSearchQuery.parse(query.trimmingCharacters(in: .whitespaces)).adding(chips), waits: waits)
    }

    /// Every note that says `query` and has `folder` in its path, with the
    /// words it says it with, by path: what a folder's own filter adds to
    /// titles and first lines. `query` is plain words, as that filter always
    /// took it: no `-word`, `#tag` or `is:`. A keystroke stops the one before it.
    func words(saying query: String, under folder: String) async -> [String: String] {
        cancelSearch()
        var filters = SearchFilters()
        if !folder.isEmpty { filters.paths = [folder + "/"] }
        let found = await results(of: ParsedSearchQuery(text: query, filters: filters, filtered: !folder.isEmpty), limit: .max)
        return Dictionary(found.map { ($0.path, $0.preview) }, uniquingKeysWith: { first, _ in first })
    }

    /// Seconds a flow test holds every answer back (`-KoreSearchHold`), to see
    /// what a list shows while it waits for one.
    private static let searchHold = UserDefaults.standard.double(forKey: "KoreSearchHold")

    private func results(of parsed: ParsedSearchQuery, limit: Int = 100, waits: Bool = true) async -> [NoteSummary] {
        let vault = self.vault
        if Self.searchHold > 0 { try? await Task.sleep(for: .seconds(Self.searchHold)) }
        while !Task.isCancelled {
            // Nil when another page's keystroke stopped it: this one still wants its answer.
            if let found = await Task.detached(priority: .userInitiated, operation: { vault.search(parsed, limit: limit, waits: waits) }).value { return found }
        }
        return []
    }

    /// Stops the query running in the index (a new keystroke made it stale).
    func cancelSearch() { vault.index?.cancelSearch() }

    /// The list narrowed to `query`, for the note pickers.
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

    /// Counts the task scans begun: only the newest may land, so a slow
    /// older one never puts back a list (or reminders) as they were.
    @ObservationIgnored private var taskScans = 0
    @ObservationIgnored private var doneScans = 0

    /// `scan` is the vault's own; tests hold one back to land it late.
    func loadTasks(scan: @escaping @Sendable (Vault) throws -> [TaskItem] = { try $0.scanTasks() }) async {
        Perf.shared.begin("tasks_load")
        taskScans &+= 1
        let scanNumber = taskScans
        let vault = self.vault, listed = tasks
        // A scan that found what is already listed changes nothing: Tasks
        // reloads each time it comes on screen, and a new array would regroup
        // every view on the main thread for the same tasks. The comparison
        // runs off the main thread too.
        enum Scan: Sendable { case failed, same, found([TaskItem]) }
        let scan = await Task.detached(priority: .userInitiated) { () -> Scan in
            guard let found = try? scan(vault) else { return .failed }
            return found == listed ? .same : .found(found)
        }.value
        Perf.shared.end("tasks_load")
        guard scanNumber == taskScans else { return }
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
        await changeTasks([task]) { try $0.toggleTask($1) }.failed == 0
    }

    /// Runs a change to each task's line off the main thread. A line that
    /// moved under us counts as failed (the list then reloads from disk).
    /// Told to the open editor and every list as any write made here is.
    func changeTasks(_ tasks: [TaskItem], _ edit: @escaping @Sendable (Vault, TaskItem) throws -> NoteChange) async -> TaskBatch {
        let vault = self.vault
        let batch = await Task.detached(priority: .userInitiated) { vault.change(tasks) { try edit(vault, $0) } }.value
        wrote(batch.changes)
        if batch.failed > 0 { await loadTasks() }
        return batch
    }

    /// Approves, sends back, hands over or comments on a task.
    func take(_ step: TaskStep, on task: TaskItem) async -> TaskBatch {
        await changeTasks([task]) { try $0.take(step, on: $1) }
    }

    /// What an opened task shows: what is written under it, and the notes
    /// linked there. Nil when the task is no longer where it was.
    func thread(of task: TaskItem) async -> OpenedThread? {
        let vault = self.vault
        let found: (thread: TaskThread, paths: [(text: String, path: String)])? = await Task.detached(priority: .userInitiated) {
            guard let thread = try? vault.thread(of: task) else { return nil }
            return (thread, thread.links.compactMap { text in vault.resolve(link: text).map { (text, $0) } })
        }.value
        return found.map { found in
            OpenedThread(found.thread, links: found.paths.compactMap { link in note(at: link.path).map { (link.text, $0) } })
        }
    }

    /// Takes a change back; false when one of its notes was edited since.
    func undo(_ changes: [NoteChange]) async -> Bool {
        let vault = self.vault
        let ok = await Task.detached(priority: .userInitiated) { (try? vault.undo(changes)) != nil }.value
        if ok { wrote(changes) }
        return ok
    }

    /// A write made here to `path`: the open editor and the lists pick it up
    /// the way they pick up a Shortcut's write.
    func wrote(_ path: String) {
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        noteChanged(path)
    }

    /// The same for each note `changes` wrote, once.
    private func wrote(_ changes: [NoteChange]) {
        for path in Set(changes.map(\.path)) { wrote(path) }
    }

    /// Ticked tasks for the Done view; nil until first asked for.
    private(set) var completedTasks: [TaskItem]? { didSet { tasksVersion &+= 1 } }

    func loadCompletedTasks(scan: @escaping @Sendable (Vault) -> [TaskItem] = { $0.completedTasks() }) async {
        doneScans &+= 1
        let scanNumber = doneScans
        let vault = self.vault
        let listed = completedTasks
        // Compared off the main thread; an equal list is not written again.
        let done = await Task.detached(priority: .userInitiated) { () -> [TaskItem]? in
            let found = scan(vault)
            return found == listed ? nil : found
        }.value
        guard scanNumber == doneScans else { return }
        if let done { completedTasks = done }
    }

    /// New words, due date and time, or priority for a task. False when the line moved under us.
    func updateTask(_ task: TaskItem, text: String, due: Date?, time: String?, priority: Int) async -> Bool {
        await changeTasks([task]) { try $0.updateTask($1, text: text, due: due, time: time, priority: priority) }.failed == 0
    }

    /// The task's line made a plain bullet.
    func convertTaskToBullet(_ task: TaskItem) async -> Bool {
        await changeTasks([task]) { try $0.convertTaskToBullet($1) }.failed == 0
    }

    /// The projects a task can move to (task-move-picker.tsx): the vault's
    /// folder notes, named by their folder.
    func taskMoveProjects() -> [TaskProject] {
        notes.map(\.path).filter(TaskProjects.isFolderNote)
            .map { TaskProject(path: $0, title: ($0 as NSString).deletingLastPathComponent.components(separatedBy: "/").last ?? $0) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// A project's headings a task can land under, read when it is picked.
    func taskSections(of path: String) async -> [String] {
        let vault = self.vault
        return await Task.detached(priority: .userInitiated) { (try? vault.read(path)).map(TaskMove.sections) ?? [] }.value
    }

    /// Moves tasks (with their subtasks) to a project or section; what
    /// was written comes back for the undo, nil when a line moved under us.
    func moveTasks(_ tasks: [TaskItem], to target: TaskMove.Target) async -> [NoteChange]? {
        let vault = self.vault
        let done = await Task.detached(priority: .userInitiated) { try? vault.moveTasks(tasks, to: target) }.value
        guard let done else { await loadTasks(); return nil }
        wrote(done)
        return done
    }

    func removeTask(_ task: TaskItem) async -> Bool {
        await changeTasks([task]) { try $0.removeTask($1) }.failed == 0
    }

    /// A new task at the end of `path`.
    func addTask(words: String, due: Date?, time: String?, priority: Int, to path: String) async -> Bool {
        let vault = self.vault
        let ok = await Task.detached(priority: .userInitiated) { (try? vault.addTask(words: words, due: due, time: time, priority: priority, to: path)) != nil }.value
        if ok { wrote(path) }
        return ok
    }

    /// A block of lines moved to `day`'s daily note (born from its template
    /// when there is none). Returns where it landed, nil when the write failed.
    func moveBlock(_ block: String, toDay day: Date) async -> MovedBlock? {
        let path = daily.path(for: day)
        let vault = self.vault
        let seed = exists(path) ? nil : NoteTemplates.seed(forPath: path, dailyDate: day, vault: vault)
        guard let landing = await Task.detached(priority: .userInitiated, operation: { try? vault.appendBlock(block, to: path, seed: seed) }).value else { return nil }
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        noteChangedOnDisk(path)
        return MovedBlock(path: path, landing: landing)
    }

    /// An undone move: the block leaves its new note again. False when its
    /// lines can't be told from others there any more, or the write failed.
    func takeBack(_ moved: MovedBlock) async -> Bool {
        let vault = self.vault
        let ok = await Task.detached(priority: .userInitiated) { (try? vault.removeBlock(moved.landing, from: moved.path)) == true }.value
        guard ok else { return false }
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: moved.path)
        noteChangedOnDisk(moved.path)
        return true
    }

    /// A block moved to another note, and where its lines landed there.
    struct MovedBlock: Sendable, Equatable {
        let path: String
        let landing: Vault.BlockLanding
    }

    /// The row for a task's note, also for daily notes the list leaves out.
    func note(for task: TaskItem) -> NoteSummary {
        note(at: task.notePath)
            ?? NoteSummary(path: task.notePath, title: task.noteTitle, preview: "", modified: task.noteModified, folder: (task.notePath as NSString).deletingLastPathComponent)
    }

    // MARK: Graph

    /// The note a `[[link]]` names (`Vault.resolve`), as the index stands.
    func resolve(_ link: String) -> NoteSummary? {
        vault.resolve(link: link, waiting: false).flatMap { exists($0) ? summary(at: $0) : nil }
    }

    /// A note at `path`: the list's entry, else one read from its file.
    func summary(at path: String) -> NoteSummary {
        note(at: path) ?? vault.summary(of: path)
            ?? NoteSummary(path: path, title: NoteNaming.stem(path), preview: "", modified: Date(), folder: Vault.folder(of: path))
    }

    /// The backlinks for a page that shows them, answered as `answer` does.
    func backlinks(to note: NoteSummary, show: ([Backlink]) -> Void) async {
        await answer({ await backlinks(to: note, waits: $0) }, show: show)
    }

    func backlinks(to note: NoteSummary, waits: Bool = true) async -> [Backlink] {
        Perf.shared.begin("backlinks_load")
        let vault = self.vault
        let found = await Task.detached(priority: .userInitiated) { vault.backlinks(to: note.path, waits: waits) }.value
        Perf.shared.end("backlinks_load")
        return found
    }

    /// Notes naming `note`'s title without linking it (`Vault.unlinkedMentions`).
    func unlinkedMentions(to note: NoteSummary) async -> [UnlinkedMention] {
        let vault = self.vault
        return await Task.detached(priority: .utility) { vault.unlinkedMentions(to: note.path) }.value
    }

    /// Makes a mention a `[[link]]` on a fresh read of its note; false when
    /// none is left there to link.
    func linkMention(_ mention: UnlinkedMention) async -> Bool {
        let vault = self.vault
        let linked = await Task.detached(priority: .userInitiated) { (try? vault.linkMention(mention)) == true }.value
        if linked { wrote(mention.note.path) }
        return linked
    }

    /// The notes linking to `note`, by path, in no order: for callers that
    /// only need who or how many. Unlike `backlinks(to:)` it reads no file
    /// for a context line, so a graph or a count costs one query.
    func linkSources(of note: NoteSummary) async -> [String] {
        let vault = self.vault
        return await Task.detached(priority: .userInitiated) { vault.linkSources(of: note.path) }.value
    }

    func tags() async -> [TagCount] {
        Perf.shared.begin("tags_load")
        let vault = self.vault
        let found = await Task.detached(priority: .userInitiated) { vault.tags() }.value
        Perf.shared.end("tags_load")
        return found
    }

    /// The tags nested on `/`, for the sidebar's Tags shelf.
    func tagTree() async -> [TagNode] {
        let vault = self.vault
        return await Task.detached(priority: .userInitiated) { vault.tagTree() }.value
    }

    /// Every tag, most used first, for `#query` suggestions: loaded once,
    /// then grown by the tags typed or added in this app.
    @ObservationIgnored private var tagNames: [String]?
    /// The load under way, for a suggestion card to fill in once it ends.
    @ObservationIgnored private(set) var tagLoad: Task<Void, Never>?

    func tagSuggestions(for query: String, limit: Int = 8) -> [String] {
        if tagNames == nil {
            tagNames = []
            tagLoad = Task {
                defer { tagLoad = nil }
                let vault = self.vault
                tagNames = (await Task.detached(priority: .userInitiated) { vault.tags(members: false) }.value).map(\.tag)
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

    /// Shows the pinned notes in this order at once; the files, written
    /// next (`pinned: <place>`), say the same.
    func showPinOrder(_ paths: [String]) {
        let places = Dictionary(uniqueKeysWithValues: paths.enumerated().map { ($1, Double($0)) })
        let placed = { (note: NoteSummary) -> NoteSummary in
            guard let place = places[note.path] else { return note }
            var note = note
            note.pinOrder = place
            return note
        }
        notes = notes.map(placed)
        days = days.map(placed)
    }

    // MARK: File actions (rename, move, delete)

    /// Where the files this app renamed, moved, trashed or put back went, in order.
    @ObservationIgnored private(set) var fileMoves: [(from: String, to: String)] = [] {
        didSet { if let move = fileMoves.last { onFileMove?(move.from, move.to) } }
    }
    /// A file that is no note went from one path to another.
    func fileMoved(from old: String, to new: String) { fileMoves.append((old, new)) }
    /// Hears each of them, for what the app keeps by path outside the vault.
    @ObservationIgnored var onFileMove: ((_ from: String, _ to: String) -> Void)?
    /// The notes and folders being moved right now.
    @ObservationIgnored private var moving: [String] = []
    /// The new notes open with nothing written yet, by the path kept for each.
    var drafts: [String: NoteDraft] = [:]

    /// Where the note that was at `path` is now, after the moves from
    /// `since` on (a count of `fileMoves`) and any still under way: in
    /// `.trash/` when it was deleted.
    func whereabouts(of path: String, since: Int) async -> String {
        while true {
            let now = place(of: path, since: since)
            guard moving.contains(where: { now == $0 || now.hasPrefix($0 + "/") }) else { return now }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    func place(of path: String, since: Int) -> String {
        fileMoves.dropFirst(since).reduce(path) { VaultPath.moved($0, from: $1.from, to: $1.to) }
    }

    /// The private links on their way to or from GitHub, one per note: kept
    /// here and not on the page, so a note closed and opened again, or renamed
    /// meanwhile, can't send a second gist.
    private var linkWork: [(path: String, since: Int, label: String)] = []

    /// What the note's private link is busy with ("Publishing…").
    func linkWork(on path: String) -> String? {
        linkWork.first { place(of: $0.path, since: $0.since) == path }?.label
    }

    func beginLinkWork(_ label: String, on path: String) { linkWork.append((path, fileMoves.count, label)) }

    func endLinkWork(on path: String, since: Int) { linkWork.removeAll { $0.path == path && $0.since == since } }

    private func moved(_ path: String) {
        if let at = moving.firstIndex(of: path) { moving.remove(at: at) }
    }

    /// Every rename, move and delete: what is typed in `path` (a note, or a
    /// folder of them) reaches the disk first, and no editor writes there
    /// after. When the file stays, its editors go back to saving it.
    private func taking<T: Sendable>(_ path: String, _ change: @escaping @Sendable (Vault) throws -> T) async throws -> T {
        NotificationCenter.default.post(name: .koreRetireEditor, object: path)
        let vault = self.vault
        do {
            guard await NoteWrites.shared.settled(vault.url(for: path)) else { throw Vault.FileError.unsaved }
            return try await Task.detached(priority: .userInitiated) { try change(vault) }.value
        } catch {
            revive(path)
            throw error
        }
    }

    private func revive(_ path: String) {
        NotificationCenter.default.post(name: .koreRetireEditor, object: path, userInfo: ["revive": true])
    }

    /// Another device moved notes. The words being typed in one reach its new
    /// path first; then its pages go on there (`fileMoves`). A page whose words
    /// can't be written stays: it is the only place that has them.
    func follow(_ left: [Departure]) async {
        let vault = self.vault
        for departure in left {
            guard let new = departure.movedTo, Vault.present(vault.url(for: new)) else { continue }
            await pagesFollow(from: departure.path, to: new).value
        }
    }

    /// What is open on `path` goes on at `new`: the words first, then the pages.
    @discardableResult
    func pagesFollow(from path: String, to new: String) -> Task<Void, Never> {
        let vault = self.vault
        moving.append(path)
        NotificationCenter.default.post(name: .koreNoteMoved, object: Departure(path: path, movedTo: new))
        return Task {
            defer { moved(path) }
            guard await NoteWrites.shared.settled(vault.url(for: new)), vault.root == self.vault.root else { return }
            fileMoves.append((path, new))
            revision += 1
        }
    }

    /// Renames a note, and the links to it. Returns its new summary.
    /// `oldTitle` is the title it had, when a new one names the file.
    func rename(_ note: NoteSummary, to title: String, oldTitle: String? = nil) async throws -> NoteSummary {
        moving.append(note.path)
        defer { moved(note.path) }
        let result = try await taking(note.path) { try $0.rename(note.path, to: title, oldTitle: oldTitle) }
        if result.path == note.path { revive(note.path) }
        replace(note.path, with: result.path)
        await relinked(result.relinked)
        return summary(at: result.path)
    }

    /// A title that changed from `old` and leaves the file's name as it is:
    /// the links that went by the old one follow. False when they could not:
    /// the title is not on disk, or the index is still being read.
    @discardableResult
    func followTitle(of path: String, from old: String) async -> Bool {
        let vault = self.vault
        guard await NoteWrites.shared.settled(vault.url(for: path)) else { return false }
        let following = Task.detached(priority: .userInitiated) { try vault.followTitle(of: path, from: old) }
        guard let changed = try? await following.value else { return false }
        await relinked(changed)
        return true
    }

    /// Links were rewritten in these notes and canvases: the list, sync and
    /// whatever shows them take it in, however many they are.
    func relinked(_ paths: [String]) async {
        guard !paths.isEmpty else { return }
        let notes = paths.filter(VaultPath.isNote)
        await notesChangedOnDisk(notes, removed: [])
        onLocalChange?(paths)
        for path in notes { NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path, userInfo: ["listed": true]) }
        Vault.filesChanged(paths.filter { !VaultPath.isNote($0) })
    }

    func move(_ note: NoteSummary, toFolder folder: String) async throws -> NoteSummary {
        moving.append(note.path)
        defer { moved(note.path) }
        let result = try await taking(note.path) { try $0.move(note.path, toFolder: folder) }
        if result.path == note.path { revive(note.path) }
        replace(note.path, with: result.path)
        await relinked(result.relinked)
        return summary(at: result.path)
    }

    /// Moves the note to the vault's trash. Returns where it went, for Undo.
    func trash(_ note: NoteSummary) async throws -> String { try await trash(at: note.path) }

    /// The same for a note no list shows, as a type's definition.
    func trash(at path: String) async throws -> String {
        moving.append(path)
        defer { moved(path) }
        let trashed = try await taking(path) { try $0.trash(path) }
        fileMoves.append((path, trashed))
        noteRemovedOnDisk(path)
        return trashed
    }

    /// A note left the vault (deleted here, or by sync): its row goes.
    func noteRemovedOnDisk(_ path: String) {
        vault.index?.wrote([path])
        show([], gone: [path])
        if path.hasPrefix("tags/") { Task { await reloadTypes() } }
        onLocalChange?([path])
    }

    /// Puts a trashed note back. False when it can't go there: another note has its name now.
    @discardableResult
    func restore(_ trashed: String, to path: String) async -> Bool {
        let vault = self.vault
        guard (try? await Task.detached(priority: .userInitiated) { try vault.restore(trashed, to: path) }.value) != nil else { return false }
        fileMoves.append((trashed, path))
        revive(path)
        // A page still open on it (a day's) shows its text again.
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        noteChangedOnDisk(path)
        return true
    }

    func folders() async -> [String] {
        let vault = self.vault
        return await Task.detached(priority: .userInitiated) { vault.folders() }.value
    }

    /// Renames or moves a folder: every note row under it follows, and the
    /// notes whose links were rewritten refresh.
    func moveFolder(_ folder: String, to destination: String) async throws {
        moving.append(folder)
        defer { moved(folder) }
        let changed = try await taking(folder) { try $0.moveFolder(folder, to: destination) }
        if folder == destination { revive(folder) }
        fileMoves.append((folder, destination))
        let prefix = folder + "/"
        forget { $0.hasPrefix(prefix) }
        var moved: [NoteSummary] = []
        notes = notes.map { note in
            guard note.path.hasPrefix(prefix) else { return note }
            let path = destination + "/" + note.path.dropFirst(prefix.count)
            let next = NoteSummary(path: path, title: note.title, preview: note.preview, modified: note.modified, folder: (path as NSString).deletingLastPathComponent, pinned: note.pinned, aliases: note.aliases, pinOrder: note.pinOrder)
            moved.append(next)
            return next
        }
        conflicts = conflicts.map { $0.path.hasPrefix(prefix) ? ConflictedNote(path: destination + "/" + $0.path.dropFirst(prefix.count), title: $0.title) : $0 }
        noteTags = Dictionary(noteTags.map { key, tags in (key.hasPrefix(prefix) ? destination + "/" + key.dropFirst(prefix.count) : key, tags) }, uniquingKeysWith: { a, _ in a })
        if opens.keys.contains(where: { $0.hasPrefix(prefix) }) {
            saveOpens(Dictionary(opens.map { key, at in (key.hasPrefix(prefix) ? destination + "/" + key.dropFirst(prefix.count) : key, at) }, uniquingKeysWith: max))
        }
        if pins.contains(where: { $0.kind != .type && ($0.target == folder || $0.target.hasPrefix(prefix)) }) { movePins(under: folder, to: destination) }
        SubfolderPages.moved(folder, to: destination)
        revision += 1
        onLocalChange?(nil)
        let gone = prefix
        Task.detached(priority: .background) {
            for note in moved {
                await NoteSearchIndex.remove(gone + note.path.dropFirst(destination.count + 1))
                await NoteSearchIndex.update(note)
            }
        }
        await relinked(changed)
        // Days that moved may be notes now, and the other way round.
        if daily.folder == folder || daily.folder.hasPrefix(prefix) || folder.hasPrefix(daily.folder + "/")
            || daily.folder == destination || destination.hasPrefix(daily.folder + "/") { await load() }
    }

    /// Moves a folder and all that is in it to the vault's trash. Returns where it went.
    @discardableResult
    func trashFolder(_ folder: String) async throws -> String {
        moving.append(folder)
        defer { moved(folder) }
        let vault = self.vault
        let trashed = try await taking(folder) { try $0.trashFolder(folder) }
        fileMoves.append((folder, trashed))
        let prefix = folder + "/"
        let gone = notes.filter { $0.path.hasPrefix(prefix) }.map(\.path)
        forget { $0.hasPrefix(prefix) }
        notes.removeAll { $0.path.hasPrefix(prefix) }
        conflicts.removeAll { $0.path.hasPrefix(prefix) }
        SubfolderPages.moved(folder, to: nil)
        revision += 1
        onLocalChange?(nil)
        Task.detached(priority: .background) { for path in gone { await NoteSearchIndex.remove(path) } }
        TodayWidgetSync.refresh(vault)
        return trashed
    }

    /// Puts a trashed folder back whole. False when it can't go there: another has its name now.
    func restoreFolder(_ trashed: String, to folder: String) async -> Bool {
        let vault = self.vault
        guard let back = try? await Task.detached(priority: .userInitiated, operation: {
            try vault.restore(trashed, to: folder)
            return vault.notePaths(in: folder)
        }).value else { return false }
        fileMoves.append((trashed, folder))
        revive(folder)
        await notesChangedOnDisk(back, removed: [])
        onLocalChange?(nil)
        return true
    }

    /// A file moved: the old row goes, the new one comes in at the top.
    private func replace(_ old: String, with new: String) {
        fileMoves.append((old, new))
        if let at = opens[old] {
            var next = opens
            next[old] = nil
            next[new] = at
            saveOpens(next)
        }
        forget { $0 == old }
        notes.removeAll { $0.path == old }
        conflicts.removeAll { $0.path == old }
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
        guard let path = try? vault.createNote(in: folder, besides: draftPaths) else { return nil }
        return made(path, titled: "Untitled")
    }

    /// A new note of `type`, in its home (or `folder`), already carrying the type.
    /// `values` are fields it starts with (a board lane's, a calendar day's).
    func newNote(of type: NoteType, titled title: String = "Untitled", in folder: String? = nil, values: [String: FrontmatterValue] = [:]) -> NoteSummary? {
        guard let path = try? vault.createNote(of: type, titled: title, in: folder, members: members(of: type.key), values: values, besides: draftPaths) else { return nil }
        return made(path, titled: title, tags: [type.key])
    }

    /// A note made from a base's view (new-note.ts): in the view's folder,
    /// with the values and tags its filters imply.
    func newNote(titled title: String, in folder: String, values: [String: FrontmatterValue], tags: [String]) -> NoteSummary? {
        var all = values
        if !tags.isEmpty { all["tags"] = .list(tags) }
        // One write with the values in: a failed second write could leave a
        // note outside the view it was made in, reported as made.
        guard let path = try? vault.createNote(named: title, in: folder, properties: all.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }, besides: draftPaths) else { return nil }
        return made(path, titled: title, tags: tags.map(NoteType.fold))
    }

    /// The note a `[[link]]` names when there is none yet, at Tauri's path.
    func createLinkedNote(_ title: String) -> NoteSummary? {
        guard let path = try? vault.createLinkedNote(titled: title) else { return nil }
        // Pages that show links to it as missing read them again.
        revision += 1
        return made(path, titled: title)
    }

    /// The row of a note just written at `path`, first in the list.
    private func made(_ path: String, titled title: String, tags: [String] = []) -> NoteSummary {
        stamp([path])
        let note = NoteSummary(path: path, title: title, preview: "", modified: Date(), folder: Vault.folder(of: path))
        notes.insert(note, at: 0)
        if !tags.isEmpty { noteTags[path] = tags }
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
        return summary(at: path)
    }

    /// What sync wrote, in one step: the rows are read off the main thread and
    /// the list changes once, however many notes came down. `row` is the
    /// index's own; tests hold one back to change the list meanwhile. A
    /// `removed` note with a file again by then has its row, as in `tookIn`.
    func notesChangedOnDisk(_ changed: [String], removed: [String], row: @escaping @Sendable (Vault, String) -> (note: NoteSummary, tags: [String])? = { $0.indexed($1) }) async {
        let vault = self.vault
        let gone = Set(removed).union(changed), taken = Set(removed).subtracting(changed)
        await Task.detached(priority: .userInitiated) { vault.index?.wrote(changed + removed) }.value
        var asked: Int, saves: Int, read: [(note: NoteSummary, tags: [String])], next: [NoteSummary], nextDays: [NoteSummary]
        // Merged off the main thread too, and again when the list changed or
        // one of these was saved meanwhile: the answer is older than that.
        repeat {
            (asked, saves) = (notesVersion, writes)
            let listed = notes, listedDays = days
            (read, next, nextDays) = await Task.detached(priority: .userInitiated) {
                let read = (changed + vault.listed(among: taken)).compactMap { row(vault, $0) }
                return (read, listed.replacing(gone, with: read.map(\.note)),
                        listedDays.replacing(gone, with: vault.days().filter { gone.contains($0.path) }))
            }.value
        } while asked != notesVersion || gone.contains(where: { (written[$0] ?? 0) > saves })
        let rows = read
        forget(where: gone.contains)
        var tags = noteTags
        for path in gone { tags[path] = nil }
        for (note, found) in rows where !found.isEmpty { tags[note.path] = found }
        notes = next
        if nextDays != days { days = nextDays }
        noteTags = tags
        revision += 1
        if gone.contains(where: { $0.hasPrefix("tags/") }) { await reloadTypes() }
        await loadConflicts()
        Task.detached(priority: .background) {
            for path in removed { await NoteSearchIndex.remove(path) }
            for (note, _) in rows { await NoteSearchIndex.update(note) }
        }
        TodayWidgetSync.refresh(vault)
    }

    /// `koreNoteChangedOnDisk` arrived: the note's row follows, unless the list
    /// already holds the change (sync puts its batch there itself).
    func heardChangeOnDisk(_ note: Notification) {
        if let path = note.object as? String, note.userInfo?["listed"] == nil { noteChangedOnDisk(path) }
    }

    /// A note written outside the editors (a Shortcut): treat it as a save.
    func noteChangedOnDisk(_ path: String) {
        guard let text = try? vault.read(path) else { return }
        vault.index?.wrote([path])
        didSave(path: path, text: text)
    }

    /// Notes another device or app wrote or removed, already so on disk: the
    /// files are read off the main thread, without waiting for the index, and
    /// the list changes once for all of them. A `removed` note may have been
    /// saved again since, even before this call: only its file tells.
    func tookIn(_ changed: [String], removed: [String]) async {
        let vault = self.vault, layout = self.layout
        let taken = Set(removed).subtracting(changed), paths = changed + taken
        vault.index?.wrote(paths)
        stamp(paths)
        var read: [String: IndexedNote] = [:], left = paths
        // Again the ones written meanwhile, whose text here may be older.
        repeat {
            let asked = writes, now = left
            let found = await Task.detached(priority: .userInitiated) {
                let absent = taken.subtracting(vault.listed(among: taken))
                return now.map { path -> IndexedNote? in
                    absent.contains(path) ? nil : (try? vault.read(path)).map { IndexedNote(path: path, source: $0, layout: layout) }
                }
            }.value
            for (path, note) in zip(now, found) { read[path] = note }
            left = paths.filter { max(written[$0] ?? 0, lastGone) > asked }
        } while !left.isEmpty
        for path in paths { readings.removeValue(forKey: path)?.cancel() }
        show(paths.compactMap { read[$0] }, gone: Set(removed.filter { read[$0] == nil }))
        if paths.contains(where: { $0.hasPrefix("tags/") }) { await reloadTypes() }
    }

    private func stamp(_ paths: [String]) {
        writes += 1
        for path in paths { written[path] = writes }
    }

    /// Counts the saves, the notes gone and what came from outside, for a
    /// reading under way: which note was written when, and when one last left.
    @ObservationIgnored private var writes = 0
    @ObservationIgnored private var written: [String: Int] = [:]
    @ObservationIgnored private var lastGone = 0
    /// What the rest of the app shows of each note saved since launch.
    @ObservationIgnored private var shapes: [String: Int] = [:]
    /// Long notes being read after a save: the next save of one replaces it.
    @ObservationIgnored private var readings: [String: Task<Void, Never>] = [:]

    /// Notes gone from their path, or replaced there: whatever is saved at it
    /// next is new, a read still under way is no longer theirs, and a day
    /// leaves the days.
    private func forget(where gone: (String) -> Bool) {
        writes += 1
        lastGone = writes
        shapes = shapes.filter { !gone($0.key) }
        for path in readings.keys.filter(gone) { readings.removeValue(forKey: path)?.cancel() }
        if days.contains(where: { gone($0.path) }) { days.removeAll { gone($0.path) } }
    }

    /// After a save: refresh the row and float it to the top, as Kore's list does.
    func didSave(path: String, text: String) {
        stamp([path])
        onLocalChange?([path])
        if path.hasPrefix("tags/") { Task { await reloadTypes() } }
        readings.removeValue(forKey: path)?.cancel()
        let layout = self.layout
        guard text.utf8.count > NoteText.headLength else {
            return show([IndexedNote(path: path, source: text, layout: layout)])
        }
        // A long note's row moves up now, and takes its new words once read.
        if let known = notes.firstIndex(where: { $0.path == path }), known > 0 {
            var note = notes[known]
            note.modified = Date()
            notes.remove(at: known)
            notes.insert(note, at: 0)
        }
        readings[path] = Task {
            let read = await Task.detached(priority: .userInitiated) { IndexedNote(path: path, source: text, layout: layout) }.value
            if !Task.isCancelled { show([read]) }
        }
    }

    /// The rows of written notes as they read now, on top of the notes or of
    /// the days (none for a template or a type's definition), and no row for
    /// the notes `gone` from their path: one change of the list, however many.
    private func show(_ read: [IndexedNote], gone: Set<String> = []) {
        let today = layout.daily.path(for: Date())
        // The Today widget shows more of the day than a row does.
        if !gone.isEmpty || read.contains(where: { $0.path == today }) { TodayWidgetSync.refresh(vault) }
        let news = read.map { (note: $0, shape: $0.shape) }.filter { isNews($0.note, shape: $0.shape) }
        guard !news.isEmpty || !gone.isEmpty else { return }
        if !gone.isEmpty {
            forget(where: gone.contains)
            // A listing under way may hold them still: it looks again.
            notesVersion &+= 1
            Task.detached(priority: .background) { for path in gone { await NoteSearchIndex.remove(path) } }
        }
        revision += 1

        var rows: [NoteSummary] = [], dayRows: [NoteSummary] = []
        var clashes = conflicts.filter { !gone.contains($0.path) }
        for path in gone where noteTags[path] != nil { noteTags[path] = nil }
        for (note, shape) in news {
            let path = note.path
            shapes[path] = shape
            var row = NoteSummary(path: path, title: note.title, preview: note.preview, modified: Date(), folder: Vault.folder(of: path), pinned: note.frontmatter.pin.isPinned, pinOrder: note.frontmatter.pin.order)
            row.aliases = note.aliases
            var tags: [String]?
            if note.kind == .note {
                rows.append(row)
                let members = note.tags.filter(\.isMember).map(\.key)
                tags = members.isEmpty ? nil : members
                Task.detached(priority: .background) { [row] in await NoteSearchIndex.update(row) }
            } else if note.kind == .daily {
                dayRows.append(row)
            }
            clashes.removeAll { $0.path == path }
            if note.hasConflict { clashes.append(ConflictedNote(path: path, title: note.title)) }
            if noteTags[path] != tags { noteTags[path] = tags }
        }
        let replaced = gone.union(news.map(\.note.path))
        putOnTop(rows, inPlaceOf: replaced, in: \.notes)
        putOnTop(dayRows, inPlaceOf: replaced, in: \.days)
        clashes.sort { $0.path < $1.path }
        if clashes != conflicts { conflicts = clashes }
    }

    /// Typing words nothing else shows changes nothing, so the lists and every
    /// kept tab stay as they are: the top row's time moves once a minute, the
    /// list's own precision.
    private func isNews(_ note: IndexedNote, shape: Int) -> Bool {
        guard shapes[note.path] == shape else { return true }
        guard note.kind == .note || note.kind == .daily else { return false }
        guard let top = (note.kind == .daily ? days : notes).first, top.path == note.path else { return true }
        return top.modified.timeIntervalSinceNow <= -60
    }

    /// `rows` first in the list, without the ones `paths` had there. With no
    /// row, a list that never held them stays untouched.
    private func putOnTop(_ rows: [NoteSummary], inPlaceOf paths: Set<String>, in list: ReferenceWritableKeyPath<VaultStore, [NoteSummary]>) {
        let listed = self[keyPath: list]
        guard !rows.isEmpty || listed.contains(where: { paths.contains($0.path) }) else { return }
        self[keyPath: list] = rows + listed.filter { !paths.contains($0.path) }
    }
}

/// An opened task's thread as both apps show it: a detail that is only a
/// link is the note itself, one tap away.
struct OpenedThread {
    let thread: TaskThread
    let details: [String]
    let notes: [NoteSummary]

    init(_ thread: TaskThread, links: [(text: String, note: NoteSummary)]) {
        self.thread = thread
        let linked = Set(links.map { "[[\($0.text)]]" })
        details = thread.notes.filter { !linked.contains($0) }
        var seen: Set<String> = []
        notes = links.map(\.note).filter { seen.insert($0.path).inserted }
    }

    /// What approving leaves the agent to do.
    func lastStep(of task: TaskItem) -> String? {
        thread.lastStep.map { "Then \(TaskPerson.name(of: task.assignee)): \(TaskText.plain($0))" }
    }
}
