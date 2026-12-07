import SwiftUI

/// Every open to-do in the vault, grouped by the note it lives in, newest
/// note first. Ticking writes `[x]` into that note's file; the row stays a
/// beat, struck through, then leaves, and a glass Undo offers it back.
struct TasksScreen: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.openNote) private var openNote
    /// Ticked and still on screen: kept here because the reload that follows
    /// the save no longer lists them.
    @State private var ticked: [String: TaskItem] = [:]
    /// Where each ticked task sat: the id of the row just above it (nil for
    /// the first row). The reload after the save drops it from the list, and
    /// it goes back in at that place, so it never jumps while it plays out.
    @State private var above: [String: String?] = [:]
    /// Left the list but still in the last load (`Self.key`): dropped once a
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
    @AppStorage("kore.tasks.view") private var view = TaskView.today
    @State private var editing: TaskItem?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let typed = query.trimmingCharacters(in: .whitespaces)
        let tasks = rows.filter { typed.isEmpty || $0.text.localizedStandardContains(typed) || $0.noteTitle.localizedStandardContains(typed) }
        List {
            ForEach(view == .all || view == .projects || view == .inbox ? Self.stable(view.groups(tasks, layout: store.daily), order: order) : view.groups(tasks, layout: store.daily)) { group in
                Section {
                    ForEach(group.tasks) { task in
                        TaskRow(task: task, ticked: (ticked[task.id] != nil) != task.checked, showNote: group.notePath == nil) {
                            tick(task)
                        } open: {
                            editing = task
                        }
                        .contextMenu {
                            Button { editing = task } label: { Label("Edit", image: "Pencil") }
                            if !task.checked {
                                Menu {
                                    ForEach([2, 1, 0], id: \.self) { level in
                                        Button { setPriority(level, of: task) } label: {
                                            Label(TaskRow.priorityName(level), image: level == 0 ? "Close" : "Flag")
                                        }
                                    }
                                } label: { Label("Priority", image: "Flag") }
                            }
                            Button {
                                Perf.shared.begin("note_open")
                                openNote(store.note(for: task))
                            } label: { Label("Open note", image: "Note") }
                        }
                        .listRowInsets(EdgeInsets(top: 0, leading: Tokens.space1, bottom: 0, trailing: Tokens.space1))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color(token: Tokens.surface))
                    }
                } header: {
                    Button {
                        guard group.notePath != nil else { return }
                        Perf.shared.begin("note_open")
                        openNote(store.note(for: group.tasks[0]))
                    } label: {
                        HStack(spacing: Tokens.space1) {
                            Text(group.notePath == nil ? group.title : Self.heading(group.title))
                                .lineLimit(1)
                                .foregroundStyle(Color(token: group.id == "overdue" ? Tokens.destructive : Tokens.textMuted))
                            if group.notePath != nil { KoreIcon(name: "ChevronRight", size: 14) }
                        }
                        .font(.inter(13, .semibold))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .textCase(nil)
                }
            }
        }
        .koreList()
        .contentMargins(.bottom, KoreTabBar.clearance, for: .scrollContent)
        .scrollDismissesKeyboard(.immediately)
        // Kore's Tasks opens on its search pill, no big title.
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: Tokens.space3) {
                SearchPill(placeholder: "Search tasks…", text: $query)
                    .padding(.horizontal, Tokens.space4)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Tokens.space2) {
                        ForEach(TaskView.allCases) { item in
                            FilterChip(title: item.title, icon: item.icon, active: view == item, menu: false) {
                                withAnimation(.snappy) { view = item }
                            }
                        }
                    }
                    .padding(.horizontal, Tokens.space4)
                }
                .sensoryFeedback(.selection, trigger: view)
            }
            .padding(.top, Tokens.space2)
            .padding(.bottom, Tokens.space2)
            .background(Color(token: Tokens.surfaceApp))
        }
        .overlay {
            if (view == .done ? store.completedTasks : store.tasks) != nil, tasks.isEmpty {
                if typed.isEmpty {
                    EmptyState(title: Self.emptyTitle(view), icon: view == .upcoming ? "CalendarDays" : "CheckCircle", message: Self.emptyMessage(view))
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
        .sheet(item: $editing) { task in
            TaskEditSheet(task: task) { text, due, time, priority in
                Task {
                    // The first time a time is set, ask to notify at it.
                    if time != nil, time != task.dueTime { await TaskReminders.requestIfNeeded() }
                    if !(await store.updateTask(task, text: text, due: due, time: time, priority: priority)) { stale += 1 }
                }
            } openNote: {
                Perf.shared.begin("note_open")
                openNote(store.note(for: task))
            }
        }
        .navigationTitle("Tasks")
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: NoteSummary.self) { NoteEditorScreen(note: $0).id($0.path) }
        .sensoryFeedback(.success, trigger: done)
        .sensoryFeedback(.warning, trigger: stale)
        // A save anywhere (an edit, a tick) can add or remove tasks.
        .task(id: store.revision) { await store.loadTasks() }
        .task(id: TaskReload(revision: store.revision, view: view)) {
            if view == .done { await store.loadCompletedTasks() }
        }
        .onAppear {
            Perf.shared.end("tasks_open")
            order = Self.rank(store.tasks)
        }
        .onChange(of: store.tasks) { _, tasks in
            if order.isEmpty { order = Self.rank(tasks) }
            hidden = hidden.filter { key in !key.hasSuffix("|open") || tasks?.contains { Self.key($0) == key } == true }
        }
        .onChange(of: store.completedTasks) { _, tasks in
            hidden = hidden.filter { key in !key.hasSuffix("|done") || tasks?.contains { Self.key($0) == key } == true }
        }
    }

    /// The list on screen: the view's tasks with the ticked ones still in
    /// the place they were ticked in, minus those that already left.
    private var rows: [TaskItem] {
        let listed = view == .done ? store.completedTasks ?? [] : store.tasks ?? []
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
                stale += 1
                return
            }
            guard !undo else { above[task.id] = nil; return }
            // The ring's spring and the strike's sweep play out in place.
            try? await Task.sleep(for: .milliseconds(900))
            // Still ticked after the pause: let it go.
            guard ticked[task.id] != nil else { return }
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .smooth(duration: 0.35)) {
                if listed(task) { hidden.insert(Self.key(task)) }
                ticked[task.id] = nil
                undoable = task
            }
            // Rows that sat under it now sit under the row above it.
            let anchor = above.removeValue(forKey: task.id) ?? nil
            for (id, value) in above where value == task.id { above[id] = anchor }
            try? await Task.sleep(for: .seconds(4))
            if undoable?.id == task.id { withAnimation(.snappy) { undoable = nil } }
        }
    }

    private func setPriority(_ level: Int, of task: TaskItem) {
        Task {
            if !(await store.updateTask(task, text: task.editableWords, due: task.due, time: task.dueTime, priority: level)) { stale += 1 }
        }
    }

    /// Puts a task that already left back: unticks it in its file.
    private func undo(_ task: TaskItem) {
        withAnimation(.snappy) { undoable = nil }
        Task {
            guard await store.toggle(task) else { stale += 1; return }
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

    static func rank(_ tasks: [TaskItem]?) -> [String: Int] {
        guard let tasks else { return [:] }
        return Dictionary(TaskView.byNote(tasks).enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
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
    /// In a day group, the note a task lives in shows under it.
    var showNote = false
    let toggle: () -> Void
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
            // The editor's own checkbox, so a task looks the same everywhere.
            Button(action: toggle) {
                // Kore's task glyphs, as on the Mac: a ring, and the ring
                // with a check in the accent once done.
                KoreIcon(name: ticked ? "CheckCircle" : "Circle", size: 22)
                    .foregroundStyle(Color(token: ticked ? Tokens.accent : Tokens.textMuted))
                    .contentTransition(.opacity)
                    .pop(on: ticked)
                    .frame(width: 44, height: 44)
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
                    if task.due != nil || showNote || task.priority > 0 || task.repeatRule != nil {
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
                            if showNote {
                                Text(TasksScreen.heading(task.noteTitle))
                                    .foregroundStyle(Color(token: Tokens.textMuted))
                                    .lineLimit(1)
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
        }
        .padding(.trailing, Tokens.space3)
        // A child task sits under its parent, one step in per level.
        .padding(.leading, CGFloat(min(task.depth, 3)) * Tokens.space6)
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
        return day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}

/// Edit a task: its words and its day. Quick days first (Today, Tomorrow,
/// Next week), the calendar for any other, as in Todoist and Kore.
struct TaskEditSheet: View {
    let task: TaskItem
    let save: (String, Date?, String?, Int) -> Void
    let openNote: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var words: String
    @State private var due: Date?
    @State private var time: String?
    @State private var pickingTime = false
    @State private var priority: Int
    @State private var repeatRule: TaskRepeat?
    @State private var picking = false
    @FocusState private var focused: Bool

    init(task: TaskItem, save: @escaping (String, Date?, String?, Int) -> Void, openNote: @escaping () -> Void) {
        self.task = task
        self.save = save
        self.openNote = openNote
        _words = State(initialValue: TaskRepeats.removing(from: task.editableWords))
        _repeatRule = State(initialValue: task.repeatRule)
        _due = State(initialValue: task.due)
        _time = State(initialValue: task.dueTime)
        _priority = State(initialValue: task.priority)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space4) {
            HStack(alignment: .top, spacing: Tokens.space2) {
                KoreIcon(name: "Circle", size: 22)
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .padding(.top, 2)
                TextField("Task", text: $words, axis: .vertical)
                    .font(.inter(17))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1...5)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(commit)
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
            HStack(spacing: Tokens.space3) {
                Button { dismiss(); openNote() } label: {
                    Label { Text(TasksScreen.heading(task.noteTitle)).lineLimit(1) } icon: { KoreIcon(name: "Note", size: 18) }
                        .font(.inter(14, .medium))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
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
        .presentationDetents(picking || pickingTime ? [.large] : [.height(260)])
        .presentationBackground(Color(token: Tokens.surfaceApp))
        .presentationCornerRadius(28)
        .sensoryFeedback(.selection, trigger: due)
        .sensoryFeedback(.selection, trigger: time)
        .sensoryFeedback(.selection, trigger: priority)
        .sensoryFeedback(.selection, trigger: repeatRule)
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

    private func chip(_ title: String, icon: String, day: Date?) -> some View {
        FilterChip(title: title, icon: icon, active: day != nil && due == day, menu: false) {
            withAnimation(.snappy) { due = day; picking = false }
        }
    }

    private func commit() {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let words = ([text, repeatRule.flatMap(TaskRepeats.format)].compactMap { $0 }).joined(separator: " ")
        if text != TaskRepeats.removing(from: task.editableWords) || repeatRule != task.repeatRule || due != task.due || time != task.dueTime || priority != task.priority { save(words, due, time, priority) }
        dismiss()
    }
}

/// Reloads the Done list after a save, and when the view switches to it.
private struct TaskReload: Equatable {
    let revision: Int
    let view: TaskView
}
