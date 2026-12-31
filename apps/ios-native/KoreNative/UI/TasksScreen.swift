import SwiftUI

/// Every open to-do in the vault, in Kore's views. Ticking writes `[x]` into
/// that note's file; the row stays, struck through, until Archive hides this
/// session's completed tasks, and a glass Undo offers the tick back.
struct TasksScreen: View, Equatable {
    /// It takes nothing from its parent: a redraw of the tabs around it
    /// (opening a note in another tab) is never its own. What it shows
    /// changes through the store and its own state.
    static func == (_: Self, _: Self) -> Bool { true }

    @Environment(VaultStore.self) private var store
    @Environment(\.openNote) private var openNote
    /// Ticked and still on screen: kept here because the reload that follows
    /// the save no longer lists them.
    @State private var ticked: [String: TaskItem] = [:]
    /// Where each ticked task sat: the id of the row just above it (nil for
    /// the first row). The reload after the save drops it from the list, and
    /// it goes back in at that place, so it never jumps while it plays out.
    @State private var above: [String: String?] = [:]
    /// Archived: left the list but still in the last load (`Self.key`): dropped once a
    /// load no longer lists them, so a task opened again elsewhere shows.
    @State private var hidden: Set<String> = []
    /// Given another day here, by id, as they were: such a row leaves at once,
    /// and shows again where it belongs once the list has read its note.
    @State private var moved: [String: TaskItem] = [:]
    /// On their way there: shown nowhere until they land.
    @State private var flying: Set<String> = []
    @State private var drag = PostponeDrag()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var done = 0
    @State private var stale = 0
    /// Group order while the screen is on: a tick saves the note, which
    /// makes it the newest and would float its group to the top under the
    /// finger, so the undo tap lands on another row. Re-sorted on appear.
    @State private var order: [String: Int] = [:]
    /// The last task that left the list, offered back on a glass Undo.
    @State private var undoable: TaskItem?
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @AppStorage(TaskView.key) private var view = TaskView.today
    @AppStorage("kore.tasks.filters") private var filters = TaskFilters()
    /// Whose tasks show.
    @AppStorage("kore.tasks.person") private var person = TaskPerson.everyone
    /// The agents' tasks nobody started show one by one.
    @State private var unfolded = false
    @State private var board = TaskBoard.empty
    /// What the groups on screen are worked out from.
    private struct ShownKey: Equatable {
        let board: TaskBoard.Source, pinned: Set<String>, typed: String, view: TaskView, filters: TaskFilters, person: TaskPerson
        let ticked: [String: TaskItem], above: [String: String?], hidden: Set<String>, order: [String: Int]
        let moved: [String: TaskItem], flying: Set<String>
    }
    @State private var shownOnce = Once<ShownKey, [TaskGroup]>()
    @State private var showFilters = false
    @State private var opened: OpenedTask?
    /// What was just done with an agent's task, offered back.
    @State private var notice: TaskNotice?
    /// The edit sheet opens with the keyboard up: a task just captured.
    @State private var focusEdit = false
    @State private var adding: TaskTarget?
    /// Bumped by a delete, a bullet or a new task, for its haptic.
    @State private var acted = 0

    var body: some View {
        let typed = query.trimmingCharacters(in: .whitespaces)
        let key = ShownKey(
            board: board.source, pinned: shownPins, typed: typed, view: view, filters: filters, person: person,
            ticked: ticked, above: above, hidden: hidden, order: order, moved: moved, flying: flying)
        let shown = shownOnce(key) {
            groups(of: rows.filter { typed.isEmpty || $0.text.localizedStandardContains(typed) || $0.noteTitle.localizedStandardContains(typed) })
        }
        List {
            ForEach(shown) { group in
                Section {
                    ForEach(unfolded || !typed.isEmpty ? group.tasks + group.folded : group.tasks) { task in
                        row(task, in: group)
                    }
                    if !group.folded.isEmpty, typed.isEmpty {
                        TaskFoldRow(tasks: group.folded, open: unfolded) { withAnimation(.koreSnappy) { unfolded.toggle() } }
                            .listRowInsets(EdgeInsets(top: 0, leading: Tokens.cardInset, bottom: 0, trailing: Tokens.cardInset))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    }
                } header: {
                    header(of: group)
                }
            }
        }
        .koreList()
        .hidesTabBarOnScroll()
        .pullToSearch()
        .scrollDismissesKeyboard(.immediately)
        .onReceive(NotificationCenter.default.publisher(for: .koreFocusTaskSearch)) { _ in searchFocused = true }
        // Kore's Tasks opens on its search pill, no big title.
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: Tokens.space3) {
                HStack(spacing: Tokens.space2) {
                    SearchPill(placeholder: "Search tasks…", text: $query, focused: $searchFocused)
                    // This session's completed tasks, hidden at a tap.
                    if !ticked.isEmpty {
                        KoreIconButton(icon: "Archive", label: "Archive \(ticked.count) completed", action: archive)
                            .transition(.scale.combined(with: .opacity))
                    }
                    KoreIconButton(icon: "Sliders", label: "Task filters", lit: filters != TaskFilters() || person != .everyone) { showFilters = true }
                }
                .padding(.horizontal, KoreLayout.margin)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Tokens.space2) {
                        // Kore's views; ticked tasks come back through the
                        // filters' Completed switch, as on Kore's iPhone.
                        ForEach(TaskView.allCases.filter { $0 != .done }) { item in
                            TaskViewChip(title: item.title, count: board.counts[item] ?? 0, active: view == item) {
                                withAnimation(.koreSnappy) { view = item }
                            }
                            .receivesTasks(.view(item), in: drag)
                        }
                    }
                    .padding(.horizontal, KoreLayout.margin)
                }
                .koreFeedback(.selection, trigger: view)
            }
            .padding(.top, Tokens.space2)
            .padding(.bottom, Tokens.space2)
            .background(Color(token: Tokens.surfaceApp))
        }
        .overlay {
            if store.tasksFailed, store.tasks == nil {
                EmptyState(title: "Couldn’t load your tasks", icon: "AlertTriangle", message: "Kore couldn’t read them just now. Nothing was changed.",
                           action: ("Try again", { Task { await store.loadTasks() } }))
            } else if (view == .done ? board.done : board.open) != nil, shown.isEmpty {
                if typed.isEmpty, person != .everyone {
                    EmptyState(title: "Nothing here for \(person == .you ? "you" : person.shownName)", icon: "CheckCircle", message: nil,
                               action: ("Show everyone’s tasks", { withAnimation(.koreSnappy) { person = .everyone } }))
                } else if typed.isEmpty {
                    EmptyState(title: Self.emptyTitle(view), icon: view == .upcoming ? "CalendarDays" : "CheckCircle", message: Self.emptyMessage(view),
                               action: view == .done ? nil : ("Add a task", { add(to: todayTarget) }))
                } else {
                    EmptyState(title: "No matches", icon: "SearchOff", message: "No open task mentions “\(typed)”.")
                }
            }
        }
        .showsPostponed(drag)
        .overlay(alignment: .bottom) {
            if let notice {
                GlassToast(text: notice.text, icon: notice.icon, action: ("Undo", { takeBack(notice) })).id(notice.id)
            } else if let undoable {
                GlassToast(text: "\(undoable.checked ? "Reopened" : "Done"): \(undoable.shownText)", icon: undoable.checked ? "Circle" : "CheckCircle",
                           action: ("Undo", { undo(undoable) }))
                    .id(undoable.id)
            }
        }
        .sheet(item: $opened, onDismiss: { focusEdit = false }) { opened in
            let task = opened.task
            if opened.editing {
                TaskEditSheet(task: task, noteTitle: task.noteTitle, completed: (ticked[task.id] != nil) != task.checked, autoFocus: focusEdit, picksDay: opened.picksDay) { text, due, time, priority in
                    Task {
                        // The first time a time is set, ask to notify at it.
                        if time != nil, time != task.dueTime { await TaskReminders.requestIfNeeded() }
                        if !(await store.updateTask(task, text: text, due: due, time: time, priority: priority)) { refused("Editing task") }
                    }
                } openNote: {
                    Perf.shared.begin("note_open")
                    openNote(store.note(for: task))
                } complete: {
                    tick(task)
                } convert: {
                    acted += 1
                    Task { if !(await store.convertTaskToBullet(task)) { refused("Converting task") } }
                } remove: {
                    acted += 1
                    Task { if !(await store.removeTask(task)) { refused("Deleting task") } }
                } discuss: {
                    self.opened = OpenedTask(task: task, editing: false)
                }
            } else {
                TaskThreadSheet(task: task, agents: TaskPerson.agents(in: board.open ?? [])) { step in
                    await take(step, on: task)
                } edit: {
                    self.opened = OpenedTask(task: task, editing: true)
                } openNote: { note in
                    Perf.shared.begin("note_open")
                    openNote(note)
                }
            }
        }
        .sheet(item: $adding) { target in
            TaskEditSheet(task: nil, noteTitle: target.title, completed: false, save: { text, due, time, priority in
                Task {
                    if time != nil { await TaskReminders.requestIfNeeded() }
                    if await store.addTask(words: text, due: due, time: time, priority: priority, to: target.path) { acted += 1 } else { refused("Adding task") }
                }
            }, openNote: nil, complete: nil, convert: nil, remove: nil, discuss: nil)
        }
        .sheet(isPresented: $showFilters) {
            TaskFiltersSheet(filters: $filters, person: $person, people: board.people, bucketFilters: view == .all)
        }
        .navigationTitle("Tasks")
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: NoteSummary.self) { NoteDestination(note: $0).id($0.path).pageSurface() }
        .koreFeedback(.success, trigger: done)
        .koreFeedback(.warning, trigger: stale)
        .koreFeedback(.impact, trigger: acted)
        .modifier(TasksUpkeep(completed: view == .done || filters.archived, person: person, checkboxes: filters.checkboxes, board: $board))
        .onChange(of: IntentInbox.shared.editTask, initial: true) { _, task in
            guard let task else { return }
            IntentInbox.shared.editTask = nil
            query = ""
            focusEdit = !task.isDiscussed
            opened = OpenedTask(task: task, editing: !task.isDiscussed)
        }
        .onChange(of: IntentInbox.shared.newTask, initial: true) { _, asked in
            guard asked else { return }
            IntentInbox.shared.newTask = false
            add(to: todayTarget)
        }
        .onAppear {
            // Done has no tab any more: its tasks are the Completed filter.
            if view == .done { view = .inbox; filters.archived = true }
            Perf.shared.end("tasks_open")
            rerank()
        }
        .onChange(of: board.source) {
            if order.isEmpty { rerank() }
            if !hidden.isEmpty { hidden.formIntersection(((board.open ?? []) + (board.done ?? [])).map(Self.key)) }
            if !moved.isEmpty { moved = moved.filter { id, task in board.open?.contains { $0.id == id && $0.raw == task.raw } == true } }
        }
    }

    // MARK: The list's parts

    /// Apart from the list, which the compiler cannot type-check in one piece.
    private func row(_ task: TaskItem, in group: TaskGroup) -> some View {
        TaskRow(task: task, ticked: (ticked[task.id] != nil) != task.checked,
                context: TaskRow.Context(showsPerson: !board.people.isEmpty || task.assignee != nil, showsDay: group.id != "today")) {
            tick(task)
        } open: {
            opened = OpenedTask(task: task, editing: !task.isDiscussed)
        }
        .postpones(task, with: drag, isEnabled: canPostpone(task)) { postpone(task, to: $0, in: group.id) }
        .contextMenu { menu(for: task, in: group) }
        .listRowInsets(EdgeInsets(top: 0, leading: Tokens.cardInset, bottom: 0, trailing: Tokens.cardInset))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    @ViewBuilder private func menu(for task: TaskItem, in group: TaskGroup) -> some View {
        Button { opened = OpenedTask(task: task, editing: true) } label: { MenuLabel("Edit", icon: "Pencil") }
        if canPostpone(task) {
            // The days a drag to the right offers.
            Menu {
                ForEach(TaskPostpone.stops(due: task.due, time: task.dueTime)) { stop in
                    Button(stop.title) { postpone(task, to: stop, in: group.id) }
                }
            } label: { MenuLabel("Move to", icon: "CalendarDays") }
        }
        // Inline, the current level checked (Tauri's hold menu).
        Picker("Priority", selection: Binding(get: { task.priority }, set: { level in
            if level != task.priority { setPriority(level, of: task) }
        })) {
            ForEach([(2, "High"), (1, "Medium"), (0, "None")], id: \.0) { level, name in
                Label(name, image: "Flag").tag(level)
            }
        }
        .pickerStyle(.inline)
        if let day = TaskDates.daily(task.notePath, layout: store.daily) {
            Button { IntentInbox.shared.day = day } label: { MenuLabel("Open the day", icon: "CalendarDays") }
        } else {
            Button {
                Perf.shared.begin("note_open")
                openNote(store.note(for: task))
            } label: { MenuLabel("Open \(task.noteTitle.isEmpty ? "note" : task.noteTitle)", icon: "Note") }
        }
    }

    private func header(of group: TaskGroup) -> some View {
        HStack(spacing: Tokens.space1) {
            Button {
                guard let path = group.notePath else { return }
                Perf.shared.begin("note_open")
                openNote(store.note(at: path) ?? store.note(for: group.tasks[0]))
            } label: {
                // Tauri's group header: an icon per kind, the name, the count.
                // The icon over the rings, the name on the tasks' text edge.
                HStack(spacing: KoreLayout.glyphGap) {
                    let style = Self.headerStyle(group)
                    if group.id == "approve" {
                        TaskMark(state: .waiting, size: KoreLayout.glyphSize).frame(width: KoreLayout.glyphSlot)
                    } else {
                        KoreGlyph(name: style.icon, tint: style.iconColor)
                    }
                    HStack(spacing: Tokens.space1) {
                        Text(group.notePath == nil ? group.title : Self.heading(group.title))
                            .font(.kore(.secondary))
                            .lineLimit(1)
                            .foregroundStyle(Color(token: style.labelColor))
                        // One just ticked is still on screen, and no longer counted.
                        let count = group.count - (group.tasks + group.folded).count { ticked[$0.id] != nil }
                        Text("\(count)")
                            .font(.kore(.secondary))
                            .monospacedDigit()
                            .contentTransition(.numericText(value: Double(count)))
                            .foregroundStyle(Color(token: Tokens.textMuted))
                    }
                }
                .frame(minHeight: Tokens.rowMinHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .receivesTasks(.group(group.id), in: drag)
            Spacer(minLength: 0)
            // Adds to today, that day or that note, like Kore's "+".
            if view != .done, let target = addTarget(group) {
                Button { add(to: target) } label: {
                    KoreIcon(name: "Plus", size: 18)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add a task to \(group.id == "today" || group.id == "current" ? "today" : Self.heading(group.title))")
            }
        }
        .font(.kore(.secondary))
        .foregroundStyle(Color(token: Tokens.textSecondary))
        .textCase(nil)
        // The header on the card content's edge (the group's icon column).
        .listRowInsets(EdgeInsets(top: 0, leading: Tokens.cardPadding, bottom: 0, trailing: Tokens.rowPadding))
    }

    /// The list on screen: the view's tasks with the ticked ones still in
    /// the place they were ticked in, minus those that already left.
    private var rows: [TaskItem] {
        let listed = view == .done ? board.done ?? [] : (board.open ?? []) + (filters.archived ? board.done ?? [] : [])
        var rows = listed.filter { ticked[$0.id] == nil }
        var waiting = ticked.values.sorted { $0.id < $1.id }
        // A ticked row can sit under another ticked row: place in passes.
        while !waiting.isEmpty {
            let before = waiting.count
            waiting.removeAll { task in
                guard let anchor = above[task.id] ?? nil else {
                    rows.insert(task, at: 0)
                    return true
                }
                guard let index = rows.firstIndex(where: { $0.id == anchor }) else { return false }
                rows.insert(task, at: index + 1)
                return true
            }
            if waiting.count == before { rows += waiting; break }
        }
        return rows.filter { !hidden.contains(Self.key($0)) && !flying.contains($0.id) && moved[$0.id]?.raw != $0.raw }
    }

    private static func key(_ task: TaskItem) -> String { "\(task.id)|\(task.checked ? "done" : "open")" }

    /// Ticks an open task (or, in Done, opens a ticked one): the row stays
    /// in place, struck through, a beat, then leaves, and Undo offers it back.
    private func tick(_ task: TaskItem) {
        let undo = ticked[task.id] != nil
        if !undo {
            let shown = rows
            above[task.id] = shown.firstIndex(where: { $0.id == task.id }).flatMap { $0 > 0 ? shown[$0 - 1].id : nil }
        }
        withAnimation(.koreSnappy) { ticked[task.id] = undo ? nil : task }
        if !undo { done += 1 }
        Task {
            guard await store.toggle(task) else {
                ticked[task.id] = nil
                above[task.id] = nil
                refused(task.checked ? "Reopening task" : "Completing task")
                return
            }
            guard !undo else { above[task.id] = nil; return }
            // The row stays, struck through, until Archive; Undo waits a while.
            withAnimation(.koreSnappy) { undoable = task }
            try? await Task.sleep(for: .seconds(4))
            if undoable?.id == task.id { withAnimation(.koreSnappy) { undoable = nil } }
        }
    }

    /// Hides this session's completed tasks, as Kore's Archive does.
    private func archive() {
        withAnimation(.koreSmooth) {
            for task in ticked.values where board.lists(task) { hidden.insert(Self.key(task)) }
            ticked = [:]
            above = [:]
            undoable = nil
        }
    }

    /// The groups the view shows. Those already on screen keep their place.
    private func groups(of tasks: [TaskItem]) -> [TaskGroup] {
        let shown = view.groups(tasks, layout: store.daily, now: board.source.day, filters: filters, person: person, pinned: shownPins, projects: board.projects)
        return view == .all || view == .projects || view == .inbox ? Self.stable(shown, order: order) : shown
    }

    private var pinnedPaths: Set<String> { Set(store.notes.lazy.filter(\.pinned).map(\.path)) }

    private func rerank() {
        order = Self.rank(board.open, pinned: pinnedPaths, projects: board.projects, layout: store.daily)
    }

    /// The pins the view on screen groups by: only All and Projects read the
    /// notes for it, so a save that changes no task redraws no other view.
    private var shownPins: Set<String> { view == .all || view == .projects ? pinnedPaths : [] }

    private var todayTarget: TaskTarget {
        TaskTarget(path: store.daily.path(for: .now), title: "Today")
    }

    /// Where a group's "+" adds a task: today's daily for Today and Current,
    /// that day's daily for a day, the note itself for a note; none for
    /// Overdue, Upcoming, Later and Inbox, which span many notes.
    private func addTarget(_ group: TaskGroup) -> TaskTarget? {
        if group.id == "today" || group.id == "current" { return todayTarget }
        if let path = group.notePath { return TaskTarget(path: path, title: Self.heading(group.title)) }
        if let day = TaskDates.iso.date(from: group.id) { return TaskTarget(path: store.daily.path(for: day), title: Self.heading(group.id)) }
        return nil
    }

    private func add(to target: TaskTarget) {
        query = ""
        adding = target
    }

    private func setPriority(_ level: Int, of task: TaskItem) {
        Task {
            if !(await store.updateTask(task, text: task.editableWords, due: task.due, time: task.dueTime, priority: level)) { refused("Editing task") }
        }
    }

    /// A write the note's file refused (the line moved under us): the haptic,
    /// and the pill that says what did not happen (Tauri's operations pill).
    private func refused(_ label: String, _ why: String? = nil) {
        stale += 1
        Operations.shared.fail(label, why ?? "The note has changed. Try again in a moment.")
    }

    /// The user's step on an agent's task: written in its note, then said
    /// with an Undo.
    private func take(_ step: TaskStep, on task: TaskItem) async -> TaskBatch {
        let batch = await store.take(step, on: task)
        guard batch.failed == 0 else {
            refused("Changing task", batch.isStale ? nil : batch.refusal?.localizedDescription)
            return batch
        }
        acted += 1
        if let text = step.outcome(for: task) { say(text, icon: step.icon, undoing: batch.changes) }
        return batch
    }

    /// Says what was done, with an Undo, for a while.
    private func say(_ text: String, icon: String, undoing changes: [NoteChange]) {
        let made = TaskNotice(text: text, icon: icon, changes: changes)
        withAnimation(.koreSnappy) { notice = made }
        Task {
            try? await Task.sleep(for: .seconds(5))
            if notice?.id == made.id { withAnimation(.koreSnappy) { notice = nil } }
        }
    }

    /// One that waits for an ok is approved first, one just ticked is done.
    private func canPostpone(_ task: TaskItem) -> Bool {
        !task.checked && ticked[task.id] == nil && !task.waitsForApproval
    }

    /// Gives a task the day its row was let go on. The row flies to where that
    /// day is listed, while its note is written; a day still to pick opens the
    /// task on the calendar.
    private func postpone(_ task: TaskItem, to stop: TaskPostpone, in group: String) {
        guard let day = stop.day else {
            drag.settle()
            opened = OpenedTask(task: task, editing: true, picksDay: true)
            return
        }
        let time = stop.time ?? task.dueTime
        let home = TaskPostpone.home(of: day, working: task.assignee != nil && task.isInProgress, in: view)
        let leaves = home != .here && home != .group(group)
        if leaves {
            withAnimation(.koreSnappy) {
                moved[task.id] = task
                flying.insert(task.id)
            }
            Task {
                await drag.fly(to: home, from: view, still: reduceMotion)
                withAnimation(.koreSnappy) { _ = flying.remove(task.id) }
            }
        } else {
            drag.settle()
        }
        Task {
            let batch = await store.changeTasks([task]) {
                try $0.updateTask($1, text: $1.editableWords, due: day, time: time, priority: $1.priority)
            }
            guard batch.failed == 0 else {
                withAnimation(.koreSnappy) { moved[task.id] = nil }
                refused("Moving task")
                return
            }
            acted += 1
            say(stop.outcome, icon: "CalendarDays", undoing: batch.changes)
            if time != nil, time != task.dueTime { await TaskReminders.requestIfNeeded() }
        }
    }

    private func takeBack(_ made: TaskNotice) {
        // A moved task's old line is back: its row has no reason to stay hidden.
        withAnimation(.koreSnappy) { notice = nil; moved = [:] }
        Task { if !(await store.undo(made.changes)) { refused("Undoing") } }
    }

    /// Puts a task that already left back: unticks it in its file.
    private func undo(_ task: TaskItem) {
        withAnimation(.koreSnappy) { undoable = nil }
        // Still struck on screen: ticking again opens it.
        if ticked[task.id] != nil { tick(task); return }
        Task {
            guard await store.toggle(task) else { refused(task.checked ? "Completing task" : "Reopening task"); return }
            withAnimation(.koreSnappy) { _ = hidden.remove(Self.key(task)) }
        }
    }

    /// A daily note's title is its file name (`2026-12-03`): show the day
    /// the way Today does instead ("Today", "Yesterday", "Tuesday, 1 December").
    static func heading(_ title: String) -> String {
        guard title.count == 10, let day = TaskDates.iso.date(from: title) else { return title }
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return DatePrefs.mobileDayTitle(day)
    }

    /// The header's icon and inks per group kind (task-group-presentation.tsx).
    static func headerStyle(_ group: TaskGroup) -> (icon: String, iconColor: UIColor, labelColor: UIColor) {
        switch group.id {
        case "approve": return ("CheckCircle", Tokens.accent, Tokens.text)
        case "current", "today": return ("Star", Tokens.accent, Tokens.text)
        case "overdue": return ("AlarmClock", Tokens.destructive, Tokens.destructive)
        case "inbox": return ("Inbox", Tokens.accent, Tokens.text)
        case "upcoming", "later": return ("Calendar", Tokens.textMuted, Tokens.text)
        default:
            if group.notePath == nil { return ("CalendarDays", Tokens.textMuted, Tokens.text) }
            if group.pinned { return ("Pin", Tokens.accent, Tokens.text) }
            if group.tasks.first?.notePath != group.notePath { return ("Folder", Tokens.textMuted, Tokens.text) }
            return ("Note", Tokens.textMuted, Tokens.textSecondary)
        }
    }

    static func emptyTitle(_ view: TaskView) -> String {
        switch view {
        case .today: "Nothing due today"
        case .upcoming: "Nothing coming up"
        case .inbox: "Inbox zero"
        case .projects: "No project tasks"
        case .all: "Nothing left to do"
        case .done: "Nothing done yet"
        }
    }

    static func emptyMessage(_ view: TaskView) -> String {
        switch view {
        case .today: "Tasks due today or written in today's note show here."
        case .upcoming: "Give a task a date and it waits here for its day."
        case .inbox: "Undated tasks from past days land here."
        case .projects: "Tasks in your regular notes gather here, by note."
        case .all: "Open to-dos from every note gather here."
        case .done: "Ticked tasks stay here, newest first, in case you need one back."
        }
    }

    static func rank(_ tasks: [TaskItem]?, pinned: Set<String>, projects: TaskProjects, layout: DailyLayout) -> [String: Int] {
        guard let tasks else { return [:] }
        let notes = TaskView.byNote(tasks) + TaskView.byProject(tasks, projects: projects, layout: layout, pinned: pinned)
        return Dictionary((notes.filter { pinned.contains($0.id) } + notes.filter { !pinned.contains($0.id) }).enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// Groups already on screen keep their place; a note that gained its
    /// first open task since goes on top, as the newest.
    static func stable(_ groups: [TaskGroup], order: [String: Int]) -> [TaskGroup] {
        guard !order.isEmpty else { return groups }
        return groups.enumerated()
            .sorted { (order[$0.element.id] ?? -1, $0.offset) < (order[$1.element.id] ?? -1, $1.offset) }
            .map(\.element)
    }
}

struct TaskRow: View {
    let task: TaskItem
    let ticked: Bool
    /// What the list around the row already says, or cannot.
    struct Context: Equatable {
        /// Who has it: said on every row once an agent has a task.
        var showsPerson = false
        /// Its due day, left out inside Today.
        var showsDay = true
    }
    var context = Context()
    let toggle: () -> Void
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.iconGap) {
            // The editor's own checkbox, so a task looks the same everywhere.
            // One that waits for an ok opens: it is approved from there.
            Button(action: task.waitsForApproval && !ticked ? open : toggle) {
                // Kore's task glyphs, as on the Mac: a ring, and the ring
                // with a check in the accent once done.
                TaskMark(state: ticked ? .done : task.checked ? .todo : task.state)
                    .contentTransition(.opacity)
                    .pop(on: ticked)
                    .frame(width: Tokens.iconColumn, height: Tokens.rowMinHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ticked ? "Mark as not done" : task.waitsForApproval ? "Open to approve" : "Mark as done")
            .onFirstTextLine(capHeight: Tokens.role(.row).capHeight)

            Button(action: open) {
                VStack(alignment: .leading, spacing: 2) {
                    let words = Self.words(task), embeds = task.embeds
                    if !words.isEmpty || embeds.isEmpty {
                        Text(words.isEmpty ? "Untitled task" : words)
                            .font(.kore(.row))
                            .foregroundStyle(Color(token: ticked ? Tokens.textMuted : Tokens.text))
                            // The strike sweeps across the words as the ring fills.
                            .textRenderer(StrikeSweep(progress: ticked ? 1 : 0, color: Color(token: Tokens.textMuted)))
                            .animation(reduceMotion ? nil : .koreSmooth, value: ticked)
                            .lineLimit(3)
                    }
                    ForEach(Array(embeds.enumerated()), id: \.offset) { TaskEmbedLine(embed: $1, ticked: ticked, leads: words.isEmpty && $0 == 0) }
                    if !TaskRowMeta.isEmpty(task, context) { TaskRowMeta(task: task, context: context) }
                }
                    .frame(maxWidth: .infinity, minHeight: KoreLayout.target, alignment: .leading)
                    .padding(.vertical, Tokens.space2)
                    .contentShape(Rectangle())
            }
            .buttonStyle(KorePressStyle())
        }
        .padding(.trailing, Tokens.rowPadding)
        // The ring in the card's icon column; a child task one step in per level.
        .padding(.leading, Tokens.rowPadding + CGFloat(min(task.depth, 3)) * Tokens.space6)
    }
}

/// A post, video or picture in a task, on one line under its words.
private struct TaskEmbedLine: View {
    let embed: InlineEmbed
    let ticked: Bool
    /// The task has no words of its own: this line reads as them.
    let leads: Bool

    var body: some View {
        HStack(spacing: Tokens.space2) {
            switch embed.kind {
            case .post: Image("BrandX").resizable().scaledToFit().frame(width: 12, height: 12).frame(width: 14, height: 14)
            case .video: KoreIcon(name: "Play", size: 14)
            case .picture: KoreIcon(name: "Image", size: 14)
            }
            Text(embed.label).lineLimit(1).strikethrough(leads && ticked, color: Color(token: Tokens.textMuted))
        }
        .font(.kore(leads ? .row : .secondary))
        .foregroundStyle(Color(token: ticked ? Tokens.textMuted : leads ? Tokens.text : Tokens.textSecondary))
        .accessibilityElement(children: .combine)
    }
}

extension TaskRow {
    /// The task's words without its priority and due stamp (they show on their own).
    static func words(_ task: TaskItem) -> String {
        task.words
    }

    static func priorityName(_ level: Int) -> String {
        switch level {
        case 2: "High priority"
        case 1: "Medium priority"
        default: "No priority"
        }
    }

    static func dueLabel(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInTomorrow(day) { return "Tomorrow" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return DatePrefs.weekdayShortDate(day)
    }
}

/// Edit a task: its words and its day. Quick days first (Today, Tomorrow,
/// Next week), the calendar for any other, as in Todoist and Kore.
struct TaskEditSheet: View {
    /// The task being edited; nil for a new one.
    let task: TaskItem?
    let noteTitle: String
    /// Ticked, so the action says Reopen.
    let completed: Bool
    let save: (String, Date?, String?, Int) -> Void
    /// The actions of an existing task; a new one has none.
    let openNote: (() -> Void)?
    let complete: (() -> Void)?
    let convert: (() -> Void)?
    let remove: (() -> Void)?
    /// Opens its details and comments, where it is handed to an agent.
    let discuss: (() -> Void)?
    /// Raise the keyboard on open for a task that already exists (one just
    /// captured); a new task always does.
    var autoFocus = false
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var words: String
    @State private var due: Date?
    @State private var time: String?
    @State private var pickingTime = false
    @State private var priority: Int
    @State private var repeatRule: TaskRepeat?
    @State private var picking: Bool

    init(task: TaskItem?, noteTitle: String, completed: Bool, autoFocus: Bool = false, picksDay: Bool = false, save: @escaping (String, Date?, String?, Int) -> Void,
         openNote: (() -> Void)?, complete: (() -> Void)?, convert: (() -> Void)?, remove: (() -> Void)?, discuss: (() -> Void)?) {
        self.task = task
        self.noteTitle = noteTitle
        self.completed = completed
        self.autoFocus = autoFocus
        self.save = save
        self.openNote = openNote
        self.complete = complete
        self.convert = convert
        self.remove = remove
        self.discuss = discuss
        _words = State(initialValue: task.map { TaskRepeats.removing(from: $0.editableWords) } ?? "")
        _repeatRule = State(initialValue: task?.repeatRule)
        _due = State(initialValue: task?.due ?? (picksDay ? Calendar.current.startOfDay(for: .now) : nil))
        _time = State(initialValue: task?.dueTime)
        _priority = State(initialValue: task?.priority ?? 0)
        _picking = State(initialValue: picksDay)
    }

    var body: some View {
        KoreSheet(title: task == nil ? "New task" : "Task") {
            content
        }
        .koreFeedback(.selection, trigger: due)
        .koreFeedback(.selection, trigger: time)
        .koreFeedback(.selection, trigger: priority)
        .koreFeedback(.selection, trigger: repeatRule)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Tokens.space4) {
            KoreCard {
            HStack(alignment: .top, spacing: Tokens.space2) {
                KoreIcon(name: "Circle", size: 22)
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .padding(.top, 2)
                // The text as a note's editor styles it: wikilinks, tags, formatting.
                TaskTextEditor(text: $words, focused: task == nil || autoFocus,
                               suggest: { store.suggestions(for: $0) }, suggestTags: { store.tagSuggestions(for: $0) },
                               typeOf: { store.types(of: $0).first }, onSubmit: commit)
                    .overlay(alignment: .topLeading) {
                        if words.isEmpty {
                            Text("Task")
                                .font(.kore(.body))
                                .foregroundStyle(Color(token: Tokens.textMuted))
                                .allowsHitTesting(false)
                        }
                    }
            }
            .padding(.horizontal, Tokens.rowPadding)
            .padding(.vertical, Tokens.space3)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Tokens.space2) {
                    let today = Calendar.current.startOfDay(for: .now)
                    chip("Today", icon: "Star", day: today)
                    chip("Tomorrow", icon: "Sun", day: Calendar.current.date(byAdding: .day, value: 1, to: today))
                    chip("Next week", icon: "CalendarDays", day: Calendar.current.date(byAdding: .day, value: 7, to: today))
                    FilterChip(title: due.map { TaskRow.dueLabel($0) } ?? "Pick a day", icon: "Calendar", active: picking, menu: true) {
                        withAnimation(.koreSnappy) { picking.toggle() }
                    }
                    FilterChip(title: time ?? "Time", icon: "History", active: pickingTime || time != nil, menu: false) {
                        withAnimation(.koreSnappy) {
                            if time == nil { time = "09:00"; due = due ?? Calendar.current.startOfDay(for: .now) }
                            pickingTime.toggle()
                            picking = false
                        }
                    }
                    if due != nil {
                        FilterChip(title: "No date", icon: "Close", active: false, menu: false) {
                            withAnimation(.koreSnappy) { due = nil; time = nil; picking = false; pickingTime = false }
                        }
                    }
                    if time != nil {
                        FilterChip(title: "No time", icon: "Close", active: false, menu: false) {
                            withAnimation(.koreSnappy) { time = nil; pickingTime = false }
                        }
                    }
                    // Kore's priority: `!` medium, `!!` high; tap again to clear.
                    FilterChip(title: "!", icon: "Flag", active: priority == 1, menu: false) {
                        withAnimation(.koreSnappy) { priority = priority == 1 ? 0 : 1 }
                    }
                    .accessibilityLabel("Medium priority")
                    FilterChip(title: "!!", icon: "Flag", active: priority == 2, menu: false) {
                        withAnimation(.koreSnappy) { priority = priority == 2 ? 0 : 2 }
                    }
                    .accessibilityLabel("High priority")
                    Menu {
                        Button { setRepeat(nil) } label: { Label("Never", image: "Close") }
                        ForEach(Self.repeats, id: \.unit) { rule in
                            Button { setRepeat(rule) } label: { Label(TaskRepeats.label(rule), image: "Refresh") }
                        }
                    } label: {
                        FilterChipLabel(title: repeatRule.map(TaskRepeats.label) ?? "Repeat", icon: "Refresh", active: repeatRule != nil, menu: true)
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityLabel("Repeat")
                }
            }
            .scrollClipDisabled()
            if pickingTime {
                DatePicker("Time", selection: timeBinding, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .transition(.opacity)
            }
            if picking {
                DatePicker("Day", selection: Binding(get: { due ?? .now }, set: { due = Calendar.current.startOfDay(for: $0) }), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .tint(Color(token: Tokens.controlTint))
                    .transition(.opacity)
            }
            if task != nil, !picking, !pickingTime {
                KoreCard {
                    // One that waits for an ok is approved where it is read.
                    if let complete, task?.waitsForApproval != true { action(completed ? "Reopen" : "Complete", icon: completed ? "Undo" : "CheckCircle", run: complete) }
                    if let discuss { action("Details and hand over", icon: "User", closes: false, run: discuss) }
                    if let convert { action("Convert to bullet", icon: "List", run: convert) }
                    if let openNote { action("Open note", icon: "Note", detail: TasksScreen.heading(noteTitle), run: openNote) }
                    if let remove { action("Delete", icon: "Trash", destructive: true, run: remove) }
                }
            }
            HStack(spacing: Tokens.space3) {
                if task == nil {
                    Label { Text(TasksScreen.heading(noteTitle)).lineLimit(1) } icon: { KoreIcon(name: "Note", size: 18) }
                        .font(.kore(.control, .medium))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                }
                Spacer()
                KorePill(title: "Save", kind: .primary, action: commit)
                    .disabled(words.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(.top, Tokens.space2)
    }

    /// The repeats the menu offers, by their unit.
    private static let repeats = [TaskRepeat(every: 1, unit: .day), TaskRepeat(every: 1, unit: .week), TaskRepeat(every: 1, unit: .month), TaskRepeat(every: 1, unit: .year)]

    private func setRepeat(_ rule: TaskRepeat?) {
        withAnimation(.koreSnappy) { repeatRule = rule }
    }

    /// The time as a wheel's date: today at `HH:MM`.
    private var timeBinding: Binding<Date> {
        Binding {
            let parts = (time ?? "09:00").split(separator: ":").compactMap { Int($0) }
            return Calendar.current.date(bySettingHour: parts.first ?? 9, minute: parts.last ?? 0, second: 0, of: .now) ?? .now
        } set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            time = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        }
    }

    /// A row of the sheet's action list: runs after the sheet closes, or in
    /// its place with `closes` off.
    private func action(_ title: String, icon: String, detail: String? = nil, destructive: Bool = false, closes: Bool = true, run: @escaping () -> Void) -> some View {
        Button { if closes { dismiss() }; run() } label: {
            KoreRow(glyph: icon, title: title, accessory: detail.map { .value($0) } ?? .none,
                    tint: destructive ? Tokens.destructive : Tokens.text,
                    glyphTint: destructive ? Tokens.destructive : Tokens.textSecondary)
                .padding(.horizontal, Tokens.rowPadding)
        }
        .buttonStyle(KorePressStyle())
    }

    private func chip(_ title: String, icon: String, day: Date?) -> some View {
        FilterChip(title: title, icon: icon, active: day != nil && due == day, menu: false) {
            withAnimation(.koreSnappy) { due = day; picking = false }
        }
    }

    private func commit() {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let words = ([text, repeatRule.flatMap(TaskRepeats.format)].compactMap { $0 }).joined(separator: " ")
        if let task {
            guard text != TaskRepeats.removing(from: task.editableWords) || repeatRule != task.repeatRule || due != task.due || time != task.dueTime || priority != task.priority else { return dismiss() }
        }
        save(words, due, time, priority)
        dismiss()
    }
}

/// Keeps the Tasks screen's board current after a save anywhere (an edit, a
/// tick). Apart from the screen, which a save that changes no task must not
/// redraw: Tasks stays built behind the other tabs, so this runs while
/// someone is writing.
private struct TasksUpkeep: ViewModifier {
    /// Whether the ticked tasks are listed too.
    let completed: Bool
    let person: TaskPerson
    let checkboxes: Bool
    @Binding var board: TaskBoard
    @Environment(VaultStore.self) private var store
    @State private var day = Calendar.current.startOfDay(for: .now)

    private struct Reload: Equatable {
        let revision: Int, completed: Bool
    }

    func body(content: Content) -> some View {
        let source = TaskBoard.Source(tasks: store.tasksVersion, notes: store.notes.count, layout: store.layoutVersion, day: day, person: person, checkboxes: checkboxes)
        content
            .task(id: store.revision) {
                day = Calendar.current.startOfDay(for: .now)
                await store.loadTasks()
            }
            .task(id: Reload(revision: store.revision, completed: completed)) {
                if completed { await store.loadCompletedTasks() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
                day = Calendar.current.startOfDay(for: .now)
            }
            .task(id: source) {
                let vault = store.vault, notes = store.notes, open = store.tasks, done = store.completedTasks, layout = store.daily
                let made = await Task.detached(priority: .userInitiated) {
                    TaskBoard.make(source, open: open, done: done, layout: layout, paths: notes.map(\.path)) { link in
                        vault.resolve(link: link).flatMap { FileManager.default.fileExists(atPath: vault.url(for: $0).path) ? $0 : nil }
                    }
                }.value
                if !Task.isCancelled { board = made }
            }
    }
}

/// A task on a sheet: edited, or opened on what was said about it.
struct OpenedTask: Identifiable {
    let task: TaskItem
    let editing: Bool
    /// Edited for its day: the calendar is open.
    var picksDay = false
    var id: String { task.id + (editing ? "|edit" : "") }
}

/// What a step on a task says once done, and the way back.
struct TaskNotice: Identifiable {
    let id = UUID()
    let text: String
    let icon: String
    let changes: [NoteChange]
}

/// Where a new task goes: a note, or a day's daily.
struct TaskTarget: Identifiable {
    let path: String
    let title: String
    var id: String { path }
}

/// A task view tab (mobile/screens/tasks.tsx): the name and its count in a
/// chip pill, accent-soft when it is the open view.
private struct TaskViewChip: View {
    let title: String
    let count: Int
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            KorePillLabel(title: title, count: count, kind: .chip(active: active))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityAddTraits(active ? [.isSelected, .isButton] : .isButton)
        .accessibilityLabel("\(title), \(count)")
    }
}
