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
    @AppStorage("kore.tasks.view") private var view = TaskView.today
    @AppStorage("kore.tasks.filters") private var filters = TaskFilters()
    @State private var counts: [TaskView: Int] = [:]
    /// Folder notes and the projects task lines link, for the Projects view.
    @State private var projects = TaskProjects.none
    @State private var showFilters = false
    @State private var editing: TaskItem?
    /// The edit sheet opens with the keyboard up: a task just captured.
    @State private var focusEdit = false
    @State private var adding: TaskTarget?
    /// Bumped by a delete, a bullet or a new task, for its haptic.
    @State private var acted = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let typed = query.trimmingCharacters(in: .whitespaces)
        let tasks = rows.filter { typed.isEmpty || $0.text.localizedStandardContains(typed) || $0.noteTitle.localizedStandardContains(typed) }
        let shown = groups(of: tasks)
        List {
            ForEach(shown) { group in
                Section {
                    ForEach(group.tasks) { task in
                        TaskRow(task: task, ticked: (ticked[task.id] != nil) != task.checked,
                                source: group.notePath == nil ? TaskDates.daily(task.notePath, layout: store.daily) : nil) {
                            tick(task)
                        } open: {
                            editing = task
                        }
                        .contextMenu {
                            Button { editing = task } label: { Label("Edit", image: "Pencil") }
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
                                Button { IntentInbox.shared.day = day } label: { Label("Open the day", image: "CalendarDays") }
                            } else {
                                Button {
                                    Perf.shared.begin("note_open")
                                    openNote(store.note(for: task))
                                } label: { Label("Open \(task.noteTitle.isEmpty ? "note" : task.noteTitle)", image: "Note") }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 0, leading: Tokens.cardInset, bottom: 0, trailing: Tokens.cardInset))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                } header: {
                    HStack(spacing: Tokens.space1) {
                        Button {
                            guard group.notePath != nil else { return }
                            Perf.shared.begin("note_open")
                            openNote(store.notes.first { $0.path == group.notePath } ?? store.note(for: group.tasks[0]))
                        } label: {
                            // Tauri's group header: an icon per kind, the name, the count.
                            // The icon over the rings, the name on the tasks' text edge.
                            HStack(spacing: Tokens.iconGap) {
                                let style = Self.headerStyle(group)
                                KoreIcon(name: style.icon, size: 16)
                                    .foregroundStyle(Color(token: style.iconColor))
                                    .frame(width: Tokens.iconColumn)
                                HStack(spacing: Tokens.space2) {
                                Text(group.notePath == nil ? group.title : Self.heading(group.title))
                                    .font(.inter(14, .medium))
                                    .lineLimit(1)
                                    .foregroundStyle(Color(token: style.labelColor))
                                Text("\(group.tasks.count)")
                                    .font(.inter(12))
                                    .monospacedDigit()
                                    .foregroundStyle(Color(token: Tokens.textMuted))
                                }
                            }
                            .frame(minHeight: Tokens.rowMinHeight)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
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
                    .font(.inter(13, .semibold))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .textCase(nil)
                    // The header on the card content's edge (the group's icon column).
                    .listRowInsets(EdgeInsets(top: 0, leading: Tokens.cardPadding, bottom: 0, trailing: Tokens.rowPadding))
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
                        roundButton("Archive", label: "Archive \(ticked.count) completed", action: archive)
                            .transition(.scale.combined(with: .opacity))
                    }
                    roundButton("Sliders", label: "Task filters", active: filters != TaskFilters(), plain: true) { showFilters = true }
                }
                .padding(.horizontal, Tokens.space4)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        // Kore's views; ticked tasks come back through the
                        // filters' Completed switch, as on Kore's iPhone.
                        ForEach(TaskView.allCases.filter { $0 != .done }) { item in
                            TaskViewChip(title: item.title, count: counts[item] ?? 0, active: view == item) {
                                withAnimation(.snappy) { view = item }
                            }
                        }
                    }
                    .padding(.horizontal, Tokens.space4)
                }
                .koreFeedback(.selection, trigger: view)
            }
            .padding(.top, Tokens.space2)
            .padding(.bottom, Tokens.space2)
            .background(Color(token: Tokens.surfaceApp))
        }
        .overlay {
            if store.tasksFailed, store.tasks == nil {
                EmptyState(title: "Couldn’t load tasks.", icon: "AlertTriangle", message: nil,
                           action: ("Try again", { Task { await store.loadTasks() } }))
            } else if (view == .done ? store.completedTasks : store.tasks) != nil, shown.isEmpty {
                if typed.isEmpty {
                    EmptyState(title: Self.emptyTitle(view), icon: view == .upcoming ? "CalendarDays" : "CheckCircle", message: Self.emptyMessage(view),
                               action: view == .done ? nil : ("Add a task", { add(to: todayTarget) }))
                } else {
                    EmptyState(title: "No tasks match", icon: "SearchOff", message: "No open task mentions “\(typed)”.")
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let undoable {
                GlassToast(text: "\(undoable.checked ? "Reopened" : "Done"): \(undoable.text)", icon: undoable.checked ? "Circle" : "CheckCircle",
                           action: ("Undo", { undo(undoable) }))
                    .id(undoable.id)
            }
        }
        .sheet(item: $editing, onDismiss: { focusEdit = false }) { task in
            TaskEditSheet(task: task, noteTitle: task.noteTitle, completed: (ticked[task.id] != nil) != task.checked, autoFocus: focusEdit) { text, due, time, priority in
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
            }
        }
        .sheet(item: $adding) { target in
            TaskEditSheet(task: nil, noteTitle: target.title, completed: false, save: { text, due, time, priority in
                Task {
                    if time != nil { await TaskReminders.requestIfNeeded() }
                    if await store.addTask(words: text, due: due, time: time, priority: priority, to: target.path) { acted += 1 } else { refused("Adding task") }
                }
            }, openNote: nil, complete: nil, convert: nil, remove: nil)
        }
        .sheet(isPresented: $showFilters) {
            TaskFiltersSheet(filters: $filters, bucketFilters: view == .all)
        }
        .navigationTitle("Tasks")
        .toolbar(.hidden, for: .navigationBar)
        .navigationTitle("Tasks")
        .navigationDestination(for: NoteSummary.self) { NoteDestination(note: $0).id($0.path) }
        .koreFeedback(.success, trigger: done)
        .koreFeedback(.warning, trigger: stale)
        .koreFeedback(.impact, trigger: acted)
        // A save anywhere (an edit, a tick) can add or remove tasks.
        .task(id: store.revision) { await store.loadTasks() }
        .task(id: TaskReload(revision: store.revision, view: view, archived: filters.archived)) {
            if view == .done || filters.archived { await store.loadCompletedTasks() }
        }
        .onChange(of: IntentInbox.shared.editTask, initial: true) { _, task in
            guard let task else { return }
            IntentInbox.shared.editTask = nil
            query = ""
            focusEdit = true
            editing = task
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
            rebuildProjects()
            order = Self.rank(store.tasks, pinned: pinnedPaths, projects: projects, layout: store.daily)
            recount()
        }
        .onChange(of: store.notes.count) { rebuildProjects() }
        .onChange(of: store.tasks) { _, tasks in
            rebuildProjects()
            if order.isEmpty { order = Self.rank(tasks, pinned: pinnedPaths, projects: projects, layout: store.daily) }
            recount()
            hidden = hidden.filter { key in !key.hasSuffix("|open") || tasks?.contains { Self.key($0) == key } == true }
        }
        .onChange(of: store.completedTasks) { _, tasks in
            hidden = hidden.filter { key in !key.hasSuffix("|done") || tasks?.contains { Self.key($0) == key } == true }
        }
    }

    /// The list on screen: the view's tasks with the ticked ones still in
    /// the place they were ticked in, minus those that already left.
    private var rows: [TaskItem] {
        let listed = view == .done ? store.completedTasks ?? [] : (store.tasks ?? []) + (filters.archived ? store.completedTasks ?? [] : [])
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
        return rows.filter { !hidden.contains(Self.key($0)) }
    }

    private static func key(_ task: TaskItem) -> String { "\(task.id)|\(task.checked ? "done" : "open")" }

    /// Still in the list the store last loaded for this task's state.
    private func listed(_ task: TaskItem) -> Bool {
        (task.checked ? store.completedTasks : store.tasks)?.contains { $0.id == task.id && $0.checked == task.checked } == true
    }

    /// Ticks an open task (or, in Done, opens a ticked one): the row stays
    /// in place, struck through, a beat, then leaves, and Undo offers it back.
    private func tick(_ task: TaskItem) {
        let undo = ticked[task.id] != nil
        if !undo {
            let shown = rows
            above[task.id] = shown.firstIndex(where: { $0.id == task.id }).flatMap { $0 > 0 ? shown[$0 - 1].id : nil }
        }
        withAnimation(.snappy) { ticked[task.id] = undo ? nil : task }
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
            withAnimation(.snappy) { undoable = task }
            try? await Task.sleep(for: .seconds(4))
            if undoable?.id == task.id { withAnimation(.snappy) { undoable = nil } }
        }
    }

    /// Hides this session's completed tasks, as Kore's Archive does.
    private func archive() {
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .smooth(duration: 0.35)) {
            for task in ticked.values where listed(task) { hidden.insert(Self.key(task)) }
            ticked = [:]
            above = [:]
            undoable = nil
        }
    }

    /// The groups the view shows. Those already on screen keep their place.
    private func groups(of tasks: [TaskItem]) -> [TaskGroup] {
        let shown = view.groups(tasks, layout: store.daily, filters: filters, pinned: view == .all || view == .projects ? pinnedPaths : [], projects: projects)
        return view == .all || view == .projects || view == .inbox ? Self.stable(shown, order: order) : shown
    }

    private var pinnedPaths: Set<String> { Set(store.notes.lazy.filter(\.pinned).map(\.path)) }

    private func rebuildProjects() {
        projects = TaskProjects.build(tasks: store.tasks ?? [], paths: store.notes.map(\.path)) { store.resolve($0)?.path }
    }

    /// How many open tasks each view holds, for the chips.
    private func recount() {
        guard let open = store.tasks else { return }
        counts = Dictionary(uniqueKeysWithValues: TaskView.allCases.filter { $0 != .done }.map { item in
            (item, item == .all ? open.count : item.groups(open, layout: store.daily, projects: projects).reduce(0) { $0 + $1.tasks.count })
        })
    }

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

    /// `plain`: the bare glyph, as Tauri's filter button beside the search.
    private func roundButton(_ icon: String, label: String, active: Bool = false, plain: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            KoreIcon(name: icon, size: 20)
                .foregroundStyle(Color(token: active ? Tokens.accent : Tokens.text))
                .frame(width: 48, height: 48)
                .background(Circle().fill(Color(token: plain ? .clear : Tokens.surfaceActive)))
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
    }

    private func setPriority(_ level: Int, of task: TaskItem) {
        Task {
            if !(await store.updateTask(task, text: task.editableWords, due: task.due, time: task.dueTime, priority: level)) { refused("Editing task") }
        }
    }

    /// A write the note's file refused (the line moved under us): the haptic,
    /// and the pill that says what did not happen (Tauri's operations pill).
    private func refused(_ label: String) {
        stale += 1
        Operations.shared.fail(label, "The note has changed. Try again in a moment.")
    }

    /// Puts a task that already left back: unticks it in its file.
    private func undo(_ task: TaskItem) {
        withAnimation(.snappy) { undoable = nil }
        // Still struck on screen: ticking again opens it.
        if ticked[task.id] != nil { tick(task); return }
        Task {
            guard await store.toggle(task) else { refused(task.checked ? "Completing task" : "Reopening task"); return }
            withAnimation(.snappy) { _ = hidden.remove(Self.key(task)) }
        }
    }

    /// A daily note's title is its file name (`2026-12-03`): show the day
    /// the way Today does instead ("Today", "Yesterday", "Tuesday, 1 December").
    static func heading(_ title: String) -> String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        guard title.count == 10, let day = parser.date(from: title) else { return title }
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    /// The header's icon and inks per group kind (task-group-presentation.tsx).
    static func headerStyle(_ group: TaskGroup) -> (icon: String, iconColor: UIColor, labelColor: UIColor) {
        switch group.id {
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
    /// In a bucket group (Inbox, Today, a day), the daily note's date the
    /// task was jotted in, on the right as Tauri's row.
    var source: Date?
    let toggle: () -> Void
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.iconGap) {
            // The editor's own checkbox, so a task looks the same everywhere.
            Button(action: toggle) {
                // Kore's task glyphs, as on the Mac: a ring, and the ring
                // with a check in the accent once done.
                KoreIcon(name: ticked ? "CheckCircle" : "Circle", size: 22)
                    .foregroundStyle(Color(token: ticked ? Tokens.accent : Tokens.textMuted))
                    .contentTransition(.opacity)
                    .pop(on: ticked)
                    .frame(width: Tokens.iconColumn, height: Tokens.rowMinHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ticked ? "Mark as not done" : "Mark as done")
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 6 }

            Button(action: open) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.words(task).isEmpty ? "Untitled task" : Self.words(task))
                        .font(.inter(16))
                        .foregroundStyle(Color(token: ticked ? Tokens.textMuted : Tokens.text))
                        // The strike sweeps across the words as the ring fills.
                        .textRenderer(StrikeSweep(progress: ticked ? 1 : 0, color: Color(token: Tokens.textMuted)))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: ticked)
                        .lineLimit(3)
                    if task.due != nil || task.priority > 0 || task.repeatRule != nil {
                        HStack(spacing: Tokens.space2) {
                            if task.priority > 0 {
                                KoreIcon(name: "Flag", size: 14)
                                    .foregroundStyle(Color(token: task.priority == 2 ? Tokens.destructive : Tokens.accent))
                                    .accessibilityLabel(Self.priorityName(task.priority))
                            }
                            if let due = task.due {
                                Label { Text(Self.dueLabel(due) + (task.dueTime.map { " · \($0)" } ?? "")) } icon: { KoreIcon(name: "Calendar", size: 14) }
                                    .foregroundStyle(Color(token: due < Calendar.current.startOfDay(for: .now) ? Tokens.destructive : Tokens.accent))
                            }
                            if let rule = task.repeatRule {
                                Label { Text(TaskRepeats.label(rule)) } icon: { KoreIcon(name: "Refresh", size: 14) }
                                    .foregroundStyle(Color(token: Tokens.textMuted))
                            }
                        }
                        .font(.inter(13))
                    }
                }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.vertical, Tokens.space2)
                    .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            if let source {
                Text(Self.shortDate(source))
                    .font(.inter(12))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.trailing, Tokens.rowPadding)
        // The ring in the card's icon column; a child task one step in per level.
        .padding(.leading, Tokens.rowPadding + CGFloat(min(task.depth, 3)) * Tokens.space6)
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

    /// Tauri's compact date: "Jul 31", with the year only away from this one.
    static func shortDate(_ day: Date, now: Date = .now) -> String {
        let sameYear = Calendar.current.isDate(day, equalTo: now, toGranularity: .year)
        return sameYear ? day.formatted(.dateTime.month(.abbreviated).day()) : day.formatted(.dateTime.month(.abbreviated).day().year())
    }

    static func dueLabel(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInTomorrow(day) { return "Tomorrow" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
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
    @State private var picking = false

    init(task: TaskItem?, noteTitle: String, completed: Bool, autoFocus: Bool = false, save: @escaping (String, Date?, String?, Int) -> Void,
         openNote: (() -> Void)?, complete: (() -> Void)?, convert: (() -> Void)?, remove: (() -> Void)?) {
        self.task = task
        self.noteTitle = noteTitle
        self.completed = completed
        self.autoFocus = autoFocus
        self.save = save
        self.openNote = openNote
        self.complete = complete
        self.convert = convert
        self.remove = remove
        _words = State(initialValue: task.map { TaskRepeats.removing(from: $0.editableWords) } ?? "")
        _repeatRule = State(initialValue: task?.repeatRule)
        _due = State(initialValue: task?.due)
        _time = State(initialValue: task?.dueTime)
        _priority = State(initialValue: task?.priority ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space4) {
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
                                .font(.inter(17))
                                .foregroundStyle(Color(token: Tokens.textMuted))
                                .allowsHitTesting(false)
                        }
                    }
            }
            .padding(Tokens.space4)
            .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Tokens.space2) {
                    let today = Calendar.current.startOfDay(for: .now)
                    chip("Today", icon: "Star", day: today)
                    chip("Tomorrow", icon: "Sun", day: Calendar.current.date(byAdding: .day, value: 1, to: today))
                    chip("Next week", icon: "CalendarDays", day: Calendar.current.date(byAdding: .day, value: 7, to: today))
                    FilterChip(title: due.map { TaskRow.dueLabel($0) } ?? "Pick a day", icon: "Calendar", active: picking, menu: true) {
                        withAnimation(.snappy) { picking.toggle() }
                    }
                    FilterChip(title: time ?? "Time", icon: "History", active: pickingTime || time != nil, menu: false) {
                        withAnimation(.snappy) {
                            if time == nil { time = "09:00"; due = due ?? Calendar.current.startOfDay(for: .now) }
                            pickingTime.toggle()
                            picking = false
                        }
                    }
                    if due != nil {
                        FilterChip(title: "No date", icon: "Close", active: false, menu: false) {
                            withAnimation(.snappy) { due = nil; time = nil; picking = false; pickingTime = false }
                        }
                    }
                    if time != nil {
                        FilterChip(title: "No time", icon: "Close", active: false, menu: false) {
                            withAnimation(.snappy) { time = nil; pickingTime = false }
                        }
                    }
                    // Kore's priority: `!` medium, `!!` high; tap again to clear.
                    FilterChip(title: "!", icon: "Flag", active: priority == 1, menu: false) {
                        withAnimation(.snappy) { priority = priority == 1 ? 0 : 1 }
                    }
                    .accessibilityLabel("Medium priority")
                    FilterChip(title: "!!", icon: "Flag", active: priority == 2, menu: false) {
                        withAnimation(.snappy) { priority = priority == 2 ? 0 : 2 }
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
                    .tint(Color(token: Tokens.accent))
                    .transition(.opacity)
            }
            if task != nil, !picking, !pickingTime {
                VStack(spacing: 0) {
                    if let complete { action(completed ? "Reopen" : "Complete", icon: completed ? "Undo" : "CheckCircle", run: complete) }
                    if let convert { action("Convert to bullet", icon: "List", run: convert) }
                    if let openNote { action("Open note", icon: "Note", detail: TasksScreen.heading(noteTitle), run: openNote) }
                    if let remove { action("Delete", icon: "Trash", destructive: true, run: remove) }
                }
            }
            HStack(spacing: Tokens.space3) {
                if task == nil {
                    Label { Text(TasksScreen.heading(noteTitle)).lineLimit(1) } icon: { KoreIcon(name: "Note", size: 18) }
                        .font(.inter(14, .medium))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                }
                Spacer()
                Button(action: commit) {
                    Text("Save")
                        .font(.inter(15, .semibold))
                        .foregroundStyle(Color(token: Tokens.textOnAccent))
                        .padding(.horizontal, Tokens.space5)
                        .frame(height: 44)
                        .background(Capsule().fill(Color(token: Tokens.accentFill)))
                }
                .buttonStyle(PressScaleStyle())
                .disabled(words.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Tokens.space4)
        .padding(.top, Tokens.space5)
        .presentationDetents(picking || pickingTime ? [.large] : [.height(task == nil ? 260 : 470)])
        .presentationBackground(Color(token: Tokens.surfaceApp))
        .presentationCornerRadius(28)
        .koreFeedback(.selection, trigger: due)
        .koreFeedback(.selection, trigger: time)
        .koreFeedback(.selection, trigger: priority)
        .koreFeedback(.selection, trigger: repeatRule)
    }

    /// The repeats the menu offers, by their unit.
    private static let repeats = [TaskRepeat(every: 1, unit: .day), TaskRepeat(every: 1, unit: .week), TaskRepeat(every: 1, unit: .month), TaskRepeat(every: 1, unit: .year)]

    private func setRepeat(_ rule: TaskRepeat?) {
        withAnimation(.snappy) { repeatRule = rule }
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

    /// A row of the sheet's action list: runs after the sheet closes.
    private func action(_ title: String, icon: String, detail: String? = nil, destructive: Bool = false, run: @escaping () -> Void) -> some View {
        Button { dismiss(); run() } label: {
            HStack(spacing: Tokens.space3) {
                KoreIcon(name: icon, size: 20)
                Text(title)
                    .font(.inter(16, .medium))
                Spacer(minLength: Tokens.space3)
                if let detail {
                    Text(detail)
                        .font(.inter(14))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(Color(token: destructive ? Tokens.destructive : Tokens.text))
            .padding(.horizontal, Tokens.space2)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }

    private func chip(_ title: String, icon: String, day: Date?) -> some View {
        FilterChip(title: title, icon: icon, active: day != nil && due == day, menu: false) {
            withAnimation(.snappy) { due = day; picking = false }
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

/// Reloads the Done list after a save, and when the view switches to it or
/// the archive is shown.
private struct TaskReload: Equatable {
    let revision: Int
    let view: TaskView
    let archived: Bool
}

/// Where a new task goes: a note, or a day's daily.
struct TaskTarget: Identifiable {
    let path: String
    let title: String
    var id: String { path }
}

/// The Tasks tab's filters: Kore's five buckets (for the All view) and
/// whether the completed history shows. Rows toggle without closing.
struct TaskFiltersSheet: View {
    @Binding var filters: TaskFilters
    let bucketFilters: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Task filters")
                .font(.inter(17, .semibold))
                .foregroundStyle(Color(token: Tokens.text))
                .padding(.bottom, Tokens.space2)
            if bucketFilters {
                row("Pinned notes", \.pinned)
                row("Current", \.current)
                row("Overdue", \.overdue)
                row("Upcoming", \.upcoming)
                row("Other notes", \.other)
                Spacer().frame(height: Tokens.space3)
            }
            row("Show archived", \.archived)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Tokens.space4)
        .padding(.top, Tokens.space5)
        .presentationDetents([.height(bucketFilters ? 450 : 190)])
        .presentationBackground(Color(token: Tokens.surfaceApp))
        .presentationCornerRadius(28)
        .koreFeedback(.selection, trigger: filters)
    }

    private func row(_ title: String, _ key: WritableKeyPath<TaskFilters, Bool>) -> some View {
        let on = filters[keyPath: key]
        return Button {
            withAnimation(.snappy) { filters[keyPath: key].toggle() }
        } label: {
            HStack(spacing: Tokens.space3) {
                ZStack {
                    RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous)
                        .fill(Color(token: on ? Tokens.accentFill : .clear))
                    RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous)
                        .strokeBorder(Color(token: on ? .clear : Tokens.rule), lineWidth: 1.5)
                    if on {
                        KoreIcon(name: "Check", size: 14)
                            .foregroundStyle(Color(token: Tokens.textOnAccent))
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(width: 22, height: 22)
                Text(title)
                    .font(.inter(16))
                    .foregroundStyle(Color(token: Tokens.text))
                Spacer(minLength: 0)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A task view tab (mobile/screens/tasks.tsx): the name and its count in a
/// 32pt pill, accent-soft when it is the open view. The tap reaches 44pt.
private struct TaskViewChip: View {
    let title: String
    let count: Int
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(.inter(14))
                    .foregroundStyle(Color(token: active ? Tokens.text : Tokens.textMuted))
                Text("\(count)").font(.inter(12)).monospacedDigit()
                    .foregroundStyle(Color(token: Tokens.textMuted))
            }
            .lineLimit(1)
            .padding(.horizontal, Tokens.space3)
            .frame(height: 32)
            .background(Capsule().fill(Color(token: active ? Tokens.accentSoft : Tokens.surfaceHover)))
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityAddTraits(active ? [.isSelected, .isButton] : .isButton)
        .accessibilityLabel("\(title), \(count)")
    }
}
