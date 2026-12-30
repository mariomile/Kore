import Foundation

/// The vault's tasks as both apps list and change them.
extension VaultStore {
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

    /// `wrote` for each note `changes` wrote, once.
    private func wrote(_ changes: [NoteChange]) {
        for path in Set(changes.map(\.path)) { wrote(path) }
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
