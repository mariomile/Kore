import AppKit
import SwiftUI

/// Tasks' selection and what is done with it (use-task-selection.ts,
/// use-task-actions.ts, use-task-move.ts): rows are picked with the mouse or
/// the keys, the only one picked is edited in place, and every change runs
/// over the whole selection, one after another, with a single undo.
@MainActor @Observable
final class TaskDesk {
    /// The popover open on a row, and the tasks it acts on.
    struct Panel {
        enum Kind { case move, schedule }
        let kind: Kind
        let tasks: [TaskItem]
        let row: TaskItem.ID
    }

    private(set) var selection = RowSelection()
    /// The task open on its details and what was said: the only one selected.
    private(set) var opened: TaskItem.ID?
    /// What it shows: all that ⌘↩ approves. Nil until it is on screen.
    @ObservationIgnored private var seen: TaskThread?
    /// What is being written under the opened task: gone when it closes.
    var reply = TaskReply()
    /// The keys are on one of the opened task's buttons.
    var onControls = false
    /// The task whose words are being typed: the only one selected, unless
    /// it opens instead (`open(_:)`).
    private(set) var editing: TaskItem?
    var draft = ""
    var panel: Panel?
    /// The task in the editor dialog (Edit…).
    var edited: TaskItem?
    /// Clicked a moment ago, and whether that ticked them: drawn so until the
    /// list drops them.
    private(set) var ticking: [TaskItem.ID: Bool] = [:]
    /// When the last of them has been on screen long enough.
    @ObservationIgnored private var shownUntil = ContinuousClock.now
    /// Ticks whose rows have not left yet. Kept apart from `ticking`, which
    /// empties in the same update that brings the new list: read there, the
    /// last tick would find nothing to animate for.
    private(set) var settling = 0

    /// The rows on screen, top to bottom.
    @ObservationIgnored private var order: [TaskItem.ID] = []
    /// The vault's tasks the ids above were read from.
    @ObservationIgnored private var known: [TaskItem] = []
    @ObservationIgnored private var version: Int?
    /// The words the field opened with.
    @ObservationIgnored private var seed = ""
    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored private weak var store: VaultStore?
    @ObservationIgnored private weak var session: MacSession?

    func attach(_ store: VaultStore, _ session: MacSession?) {
        if self.store !== store { version = nil; known = [] }
        self.store = store
        self.session = session
    }

    /// The selected tasks in the order they show.
    var selected: [TaskItem] {
        let ids = selection.kept(in: order)
        let byID = Dictionary(known.lazy.filter { self.selection.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<TaskItem.ID> = []
        return ids.compactMap { seen.insert($0).inserted ? byID[$0] : nil }
    }

    /// The tasks a command on `task` acts on: the whole selection when the
    /// task is part of one, else the task alone.
    func scope(of task: TaskItem) -> [TaskItem] {
        selection.count > 1 && selection.contains(task.id) ? selected : [task]
    }

    func shows(_ id: TaskItem.ID) -> Bool { order.contains(id) }

    /// The field holds no words: Backspace takes the row out.
    var emptied: Bool { editing != nil && draft.trimmingCharacters(in: .whitespaces).isEmpty }

    // MARK: The list

    /// The rows the page shows now: the selection follows its tasks and
    /// lets go of the ones no longer there.
    func show(_ rows: [TaskItem]) {
        follow()
        order = rows.map(\.id)
        let shown = Set(order)
        guard selection.ids.contains(where: { !shown.contains($0) }) else { return }
        select { $0.rename { shown.contains($0) ? $0 : nil } }
    }

    /// Reads the vault's tasks again. An id holds the task's place in its
    /// note, so a line that grew above a task gives it a new one.
    private func follow() {
        guard let store, store.tasksVersion != version else { return }
        version = store.tasksVersion
        let now = (store.tasks ?? []) + (store.completedTasks ?? [])
        defer { known = now }
        guard !selection.isEmpty else { return }
        let renamed = Self.renamed(from: known, to: now)
        order = order.compactMap { renamed[$0]?.id }
        selection.rename { renamed[$0]?.id }
        opened = opened.flatMap { renamed[$0]?.id }
        guard let task = editing else { return }
        editing = renamed[task.id]
        if let now = editing, draft == seed {
            seed = now.editableWords
            draft = seed
        }
    }

    /// Where each task of `old` is in `new`: by its place while its note has
    /// as many tasks as before, else by its line, when only one has it.
    static func renamed(from old: [TaskItem], to new: [TaskItem]) -> [TaskItem.ID: TaskItem] {
        let after = Dictionary(grouping: new, by: \.notePath)
        var renamed: [TaskItem.ID: TaskItem] = [:]
        for (path, before) in Dictionary(grouping: old, by: \.notePath) {
            let now = after[path] ?? []
            if now.count == before.count {
                for (task, moved) in zip(before.sorted { $0.offset < $1.offset }, now.sorted { $0.offset < $1.offset }) { renamed[task.id] = moved }
            } else {
                let was = Dictionary(grouping: before, by: \.raw), lines = Dictionary(grouping: now, by: \.raw)
                for task in before where was[task.raw]?.count == 1 && lines[task.raw]?.count == 1 { renamed[task.id] = lines[task.raw]?.first }
            }
        }
        return renamed
    }

    // MARK: Selecting

    /// A plain click on a task an agent has a part in opens it, as Space does.
    func click(_ id: TaskItem.ID, flags: NSEvent.ModifierFlags) {
        var opens = false
        select {
            guard !$0.click(id, order: order, flags: flags) else { return }
            $0.select(id)
            opens = known.first { $0.id == id }?.isDiscussed == true
        }
        if opens { open(id) }
    }

    /// Shows `id`'s details and what was said about it, under its words.
    func open(_ id: TaskItem.ID) {
        select {
            $0.select(id)
            opened = id
        }
    }

    /// What the opened `task` shows now, read for its panel.
    func read(_ task: TaskItem) async -> OpenedThread? {
        guard let found = await store?.thread(of: task), !Task.isCancelled else { return nil }
        if opened == task.id { seen = found.thread }
        return found
    }

    /// The details fold back; the task stays selected.
    func close() { select { _ in opened = nil } }

    /// Space, and a waiting task's box.
    func toggle(_ id: TaskItem.ID) { opened == id ? close() : open(id) }

    /// Space on the list.
    func toggleSelected() {
        if let id = selection.sole { toggle(id) }
    }

    func selectAll() { select { $0.selectAll(order) } }
    func clear() { select { $0.clear() } }
    func move(_ step: Int, extending: Bool) { select { $0.move(step, extending: extending, order: order) } }

    /// Esc: the words typed go, then the selection. A task that never had
    /// words leaves its note.
    func cancel() {
        if !seed.isEmpty { draft = seed }
        clear()
    }

    /// Backspace on an emptied row: it goes, and the one above is next.
    func removeEmptied() {
        guard let task = editing else { return }
        let at = order.firstIndex(of: task.id) ?? 0
        let next = order.indices.contains(at == 0 ? 1 : at - 1) ? order[at == 0 ? 1 : at - 1] : nil
        select { if let next { $0.select(next) } else { $0.clear() } }
    }

    private var sole: TaskItem? { selection.sole.flatMap { id in known.first { $0.id == id } } }

    /// Every change of the selection: the words being typed are kept first,
    /// then the only row left selected opens its field.
    private func select(_ change: (inout RowSelection) -> Void) {
        keep()
        let was = opened
        change(&selection)
        if opened != selection.sole { opened = nil }
        if opened != was { (reply, seen) = (TaskReply(), nil) }
        let task = sole.flatMap { $0.isDiscussed || $0.id == opened ? nil : $0 }
        guard task?.id != editing?.id else { return }
        editing = task
        seed = editing?.editableWords ?? ""
        draft = seed
    }

    /// The field of `task` lost the keys. The one that took its place may be
    /// open already: its words are not this field's to write.
    func leave(_ task: TaskItem) {
        if editing?.id == task.id { keep() }
    }

    /// Writes the words typed in the field; an emptied row leaves its note.
    private func keep() {
        guard let task = editing else { return }
        let words = draft.trimmingCharacters(in: .whitespaces)
        if words.isEmpty {
            editing = nil
            run(.delete, on: [task])
        } else if words != seed.trimmingCharacters(in: .whitespaces) {
            seed = words
            draft = words
            run(.words(words), on: [task])
        }
    }

    // MARK: Changing

    /// An approval of what the note no longer says.
    static let changed = "The task changed meanwhile. Read it again before you approve it."

    /// One change a command makes to each task it acts on.
    struct Change {
        let name: String
        /// Ticks the boxes: the rows show it a moment before they leave.
        var ticks = false
        /// Said with Undo once it is done to so many tasks: they left their place on the page.
        var notice: (@Sendable (Int) -> String)?
        /// Said when its one task is no longer as it was.
        var refusal: String?
        let edit: @Sendable (Vault, TaskItem) throws -> NoteChange

        func failure(_ batch: TaskBatch) -> String {
            if let refusal, batch.isStale { return refusal }
            return "Couldn’t change \(batch.failed == 1 ? "a task" : "\(batch.failed) tasks"). Try again."
        }

        static let tick = Change(name: "Complete Task", ticks: true) { try $0.toggleTask($1) }
        static let delete = Change(name: "Delete Task", notice: { "Deleted \($0 == 1 ? "1 task" : "\($0) tasks")" }) { try $0.removeTask($1) }
        static let bullet = Change(name: "Convert to Bullet") { try $0.convertTaskToBullet($1) }
        static func words(_ words: String) -> Change {
            Change(name: "Edit Task") { vault, task in
                try vault.updateTask(task, text: words, due: task.linkedDay(in: words) ?? task.due,
                                     time: task.linkedTime(in: words) ?? task.dueTime, priority: task.priority)
            }
        }
        /// No `time` keeps the one each task has.
        static func due(_ day: Date?, time: String? = nil) -> Change {
            Change(name: "Schedule Task") {
                try $0.updateTask($1, text: $1.editableWords, due: day, time: day == nil ? nil : time ?? $1.dueTime, priority: $1.priority)
            }
        }
        static func priority(_ level: @escaping @Sendable (Int) -> Int) -> Change {
            Change(name: "Change Priority") {
                try $0.updateTask($1, text: $1.editableWords, due: $1.due, time: $1.dueTime, priority: level($1.priority))
            }
        }
        static func step(_ step: TaskStep, on task: TaskItem) -> Change {
            var change = Change(name: step.actionName) { try $0.take(step, on: $1) }
            if case .approve(let seen) = step {
                change.ticks = seen.lastStep == nil
                change.refusal = TaskDesk.changed
            }
            if let outcome = step.outcome(for: task) { change.notice = { _ in outcome } }
            return change
        }
        /// none, medium, high, none (cycleTaskContentPriority).
        static let nextPriority = priority { ($0 + 1) % 3 }
    }

    func run(_ change: Change, on tasks: [TaskItem]) {
        enqueue { await self.apply(change, to: tasks) }
    }

    /// Runs `act` on the selection as it stands once the words being typed,
    /// and any change before it, are in their notes.
    private func onSelection(_ act: @escaping @MainActor ([TaskItem]) async -> Void) {
        keep()
        enqueue {
            let tasks = self.selected
            if !tasks.isEmpty { await act(tasks) }
        }
    }

    /// ⌘↩: the open ones are done, or all of them open again when all are
    /// done. Typing in a done task keeps the words and never reopens it.
    /// What waits for an ok is approved once it is open to read, never among others.
    func completeSelection() {
        if editing?.checked == true { return clear() }
        if let task = sole, task.waitsForApproval {
            guard opened == task.id else { return open(task.id) }
            if let seen { take(.approve(seen: seen), on: task) }
            return
        }
        onSelection { selected in
            let tasks = selected.filter { !$0.waitsForApproval }
            if tasks.count == 1 { self.clear() }
            await self.apply(.tick, to: tasks.allSatisfy(\.checked) ? tasks : tasks.filter { !$0.checked })
        }
    }

    func removeSelection() { onSelection { self.clear(); await self.apply(.delete, to: $0) } }
    func convertSelection() { onSelection { self.clear(); await self.apply(.bullet, to: $0) } }
    func cycleSelectionPriority() { onSelection { await self.apply(.nextPriority, to: $0) } }

    /// The selection's popover, on its active row.
    func open(_ kind: Panel.Kind) {
        onSelection { tasks in
            let row = self.selection.active.flatMap { id in tasks.first { $0.id == id } } ?? tasks[0]
            self.panel = Panel(kind: kind, tasks: tasks, row: row.id)
        }
    }

    /// A row's menu: the popover on that row, for what its commands act on.
    func open(_ kind: Panel.Kind, on task: TaskItem) {
        keep()
        enqueue { self.panel = Panel(kind: kind, tasks: self.scope(of: task), row: task.id) }
    }

    /// A row's own box: on one of several selected it ticks (or unticks)
    /// the ones like it. One that waits for an ok opens instead.
    func tick(_ task: TaskItem) {
        if task.waitsForApproval { return toggle(task.id) }
        keep()
        run(.tick, on: scope(of: task).filter { $0.checked == task.checked && !$0.waitsForApproval })
    }

    /// Approves, sends back, hands over or comments on `task`; `done` says
    /// whether it is in the note. Any step but a comment ends with the task;
    /// the words written stay until they are in the note.
    func take(_ step: TaskStep, on task: TaskItem, done: @escaping @MainActor () -> Void = {}) {
        let written = reply
        enqueue {
            defer { done() }
            if step.leaves, self.opened == task.id { self.clear() }
            if await self.apply(.step(step, on: task), to: [task]) {
                if self.reply == written { self.reply = TaskReply() }
            } else if self.selection.isEmpty, self.known.contains(where: { $0.id == task.id }) {
                self.open(task.id)
                self.reply = written
            }
        }
    }

    func schedule(_ tasks: [TaskItem], on day: Date?, time: String? = nil) {
        clear()
        run(.due(day, time: time), on: tasks)
    }

    /// A day from a row's menu, for what its commands act on; one still to
    /// pick opens the month on that row.
    func postpone(_ task: TaskItem, to stop: TaskPostpone) {
        guard let day = stop.day else { return open(.schedule, on: task) }
        schedule(scope(of: task), on: day, time: stop.time)
    }

    func move(_ tasks: [TaskItem], to target: TaskMove.Target, label: String) {
        clear()
        enqueue {
            guard let store = self.store else { return }
            guard let changes = await store.moveTasks(tasks, to: target) else {
                self.session?.notify("Couldn’t move \(tasks.count == 1 ? "the task" : "the tasks"). Try again.", failed: true)
                return
            }
            await self.reload()
            self.session?.notify("Moved \(tasks.count == 1 ? "" : "\(tasks.count) tasks ")to \(label)", undo: self.undoable(changes, named: "Move Task"))
        }
    }

    /// Whether every task was changed.
    @discardableResult
    private func apply(_ change: Change, to tasks: [TaskItem]) async -> Bool {
        guard let store, !tasks.isEmpty else { return false }
        let ids = Set(tasks.map(\.id))
        if change.ticks {
            if tasks.contains(where: { !$0.checked }) { MacAppearance.knock() }
            shownUntil = .now + .milliseconds(450)
            withAnimation(MacTokens.bouncy) { for task in tasks { ticking[task.id] = !task.checked } }
            settling += 1
        }
        let batch = await store.changeTasks(tasks, change.edit)
        let undo = batch.changes.isEmpty ? nil : undoable(batch.changes, named: change.name)
        if batch.failed > 0 {
            session?.notify(change.failure(batch), failed: true)
        } else if let notice = change.notice, let undo {
            session?.notify(notice(tasks.count), undo: undo)
        }
        guard change.ticks else {
            await reload()
            return batch.failed == 0
        }
        // The next change does not wait for the tick to be seen.
        Task {
            _ = await ticksSeen()
            await reload()
            for id in ids { ticking[id] = nil }
            try? await Task.sleep(for: .milliseconds(400))
            settling -= 1
        }
        return batch.failed == 0
    }

    /// Waits until the last tick has been seen, so a row never leaves before
    /// its line is through it. False when the wait was called off.
    func ticksSeen() async -> Bool {
        while !Task.isCancelled, shownUntil > .now { try? await Task.sleep(until: shownUntil, clock: .continuous) }
        return !Task.isCancelled
    }

    /// One change at a time: two over the same note would race.
    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let before = last
        last = Task {
            await before?.value
            await work()
        }
    }

    /// Until every change asked for is in its note and on the list.
    func settled() async {
        while let work = last {
            await work.value
            if work == last { return }
        }
    }

    private func reload() async {
        await store?.loadTasks()
        follow()
    }

    /// Puts the change on ⌘Z and returns the same undo for a notice.
    private func undoable(_ changes: [NoteChange], named name: String) -> @MainActor () -> Void {
        let undo = UndoOnce(named: name) { [weak self] in
            self?.enqueue {
                guard let self, let store = self.store else { return }
                let ok = await store.undo(changes)
                await self.reload()
                if !ok { self.session?.notify("The note changed since, so this can’t be undone.", failed: true) }
            }
        }
        undo.register()
        return { undo.run() }
    }
}

private extension TaskStep {
    /// What Edit > Undo calls it.
    var actionName: String {
        switch self {
        case .approve: "Approve Task"
        case .sendBack: "Send Back Task"
        case .handOver: "Hand Over Task"
        case .comment: "Comment on Task"
        }
    }

    /// The user is done with the task: it closes.
    var leaves: Bool { if case .comment = self { false } else { true } }
}
