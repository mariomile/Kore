import SwiftUI

/// Tasks (Tauri's tasks page): Inbox, Today, Upcoming, Projects, All and
/// Done as one segmented pill with their counts, then the tasks grouped as
/// Kore groups them (the shared `TaskView`), each group under its icon:
/// Overdue in red, Today in the accent. A click on the round box ticks it
/// in its note; the note chip on the right opens the note.
struct TasksPage: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @AppStorage("kore.mac.tasksView") private var viewName = TaskView.today.rawValue
    @State private var ticking: Set<String> = []
    /// Ticks whose row has not left yet. Kept apart from `ticking`, which
    /// empties in the same update that brings the new list: read there, the
    /// last tick would find nothing to animate for.
    @State private var settling = 0
    @State private var searching = false
    @State private var filter = ""
    @State private var adding = false
    @State private var draft = ""
    @AppStorage("kore.mac.tasksLayout") private var layout = "list"
    @AppStorage("kore.mac.tasksPriority") private var priorityFilter = "any"
    @AppStorage("kore.mac.tasksDue") private var dueFilter = "any"
    /// The All view's buckets and Show archived (task-filters-menu), the
    /// iPhone's key: the two apps keep the same filters.
    @AppStorage("kore.tasks.filters") private var filters = TaskFilters()

    private var view: TaskView { TaskView(rawValue: viewName) ?? .today }
    /// Shared by every Tasks page: opening it again draws from the last lists.
    @MainActor private static let listing = TaskListing()
    /// This page's search over its view: another pane keeps its own.
    @State private var page = TaskListing.Page()
    /// The day the groups were made for: midnight and coming back to the app
    /// move it, so Today and Overdue follow the clock without a save.
    @State private var today = Calendar.current.startOfDay(for: Date())

    private var current: TaskListing {
        let daily = store.daily
        let source = TaskListing.Source(store: ObjectIdentifier(store), tasks: store.tasksVersion, notes: store.notesVersion,
                                        filters: filters, day: today, daily: daily.folder + "|" + daily.format)
        let listing = Self.listing
        listing.update(source, open: store.tasks ?? [], done: store.completedTasks ?? [], layout: daily, now: Date()) {
            Set(store.notes.filter(\.pinned).map(\.path))
        }
        return listing
    }

    private var narrowing: TaskListing.Narrowing {
        TaskListing.Narrowing(view: view, text: filter, priority: priorityFilter, due: dueFilter)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // One line: title and count, then search, layout and + (mock "Tasks").
                AdaptiveToolbar(title: "Tasks", dismissOnSearch: searching) {
                    HStack(spacing: MacTokens.space1) {
                        PageTitle("Tasks", count: "\(openCount) open")
                        Spacer(minLength: MacTokens.space2)
                        StripButton(icon: "Search", help: "Search tasks") { searching.toggle(); if !searching { filter = "" } }
                        filterMenu
                        LayoutToggle(layout: $layout, icons: ("List", "BoardView"), values: ("list", "board"))
                            .padding(.horizontal, MacTokens.space1)
                        StripButton(icon: "Plus", help: "New task") { adding = true }
                            .accessibilityIdentifier("tasks.new")
                    }
                }
                .frame(height: 56)
                if searching { FilterField(text: $filter, placeholder: "Search or #tag…", width: 220).padding(.bottom, MacTokens.space2) }
                ScrollView(.horizontal) { views }
                    .scrollIndicators(.never)
                    .padding(.bottom, MacTokens.space2)
                if adding {
                    NewTaskField(text: $draft, commit: addTask, cancel: { adding = false; draft = "" })
                    QuickTaskHint(task: QuickTask.parse(draft))
                }
                let groups = self.groups
                if groups.isEmpty && store.tasks != nil {
                    if !filter.trimmingCharacters(in: .whitespaces).isEmpty {
                        EmptyState(icon: "SearchOff", title: "No matching tasks", detail: "Try another word or tag, or clear the search.")
                    } else if view == .done {
                        EmptyState(icon: "Checklist", title: "Nothing done yet", detail: "A checkbox in any note becomes a task here.")
                    } else {
                        EmptyState(icon: "Checklist", title: "No tasks to show", detail: "A checkbox in any note becomes a task here.")
                        SettingsButton(title: "Add a task", icon: "Plus") { adding = true }
                            .frame(maxWidth: .infinity)
                            .padding(.top, -MacTokens.space8)
                    }
                }
                if layout == "board" {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: MacTokens.space3) {
                            ForEach(groups) { group in
                                VStack(alignment: .leading, spacing: 0) {
                                    GroupHeader(group: group) { adding = true }
                                    ForEach(group.tasks) { task in
                                        TaskRow(task: task, done: task.checked || ticking.contains(task.id)) { toggle(task) }
                                    }
                                }
                                .padding(.horizontal, MacTokens.space3)
                                .padding(.bottom, MacTokens.space2)
                                .frame(width: 280, alignment: .topLeading)
                                .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl).fill(MacTokens.surfaceApp))
                            }
                        }
                        .padding(.top, MacTokens.space2)
                    }
                    .scrollIndicators(.never)
                } else {
                    // Rows are built as they scroll in: All can hold thousands.
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groups) { group in
                            GroupHeader(group: group) { adding = true }
                                .padding(.top, MacTokens.space3)
                            ForEach(group.tasks) { task in
                                TaskRow(task: task, done: task.checked || ticking.contains(task.id)) { toggle(task) }
                            }
                            .padding(.bottom, 2)
                        }
                    }
                }
            }
            .padding(.leading, NotesTable.inset)
            .padding(.trailing, NotesTable.trailing)
            .padding(.bottom, MacTokens.space8)
            .frame(maxWidth: 880, alignment: .leading)
            // A ticked task leaves and the rows below close the gap. Only a
            // tick animates: the list loading on open (or a vault change)
            // lands at once, since animating it resolved every row's colours
            // frame by frame (the page's slowest first turn in the bench).
            .animation(settling == 0 ? nil : MacTokens.snappy, value: store.tasksVersion)
            .onReceive(NotificationCenter.default.publisher(for: .koreDemoTick)) { _ in demoTick() }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: store.revision) { await store.loadTasks() }
        // Ticked tasks load for Done or Show archived only, as on iPhone.
        .task(id: CompletedLoad(revision: store.revision, needed: view == .done || filters.archived)) {
            if view == .done || filters.archived { await store.loadCompletedTasks() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in rollDay() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in rollDay() }
    }

    /// The views as filled chips, the active one in the accent's soft tone
    /// (§4 active filter chips), each with its count.
    private var views: some View {
        HStack(spacing: MacTokens.space2) {
            ForEach(TaskView.allCases) { v in
                let count = v == .done ? 0 : groups(for: v).reduce(0) { $0 + $1.tasks.count }
                let on = v == view
                Button { withAnimation(MacTokens.snappy) { viewName = v.rawValue } } label: {
                    HStack(spacing: MacTokens.space1) {
                        Text(v.title)
                        if count > 0 { Text("\(count)").opacity(0.7).monospacedDigit() }
                    }
                    .font(MacTokens.control)
                    .foregroundStyle(on ? MacTokens.accentSoftText : MacTokens.textSecondary)
                    .padding(.horizontal, MacTokens.space3)
                    .frame(height: MacTokens.rowSingle)
                    .background(Capsule().fill(on ? MacTokens.accentSoft : MacTokens.surfaceHover))
                    .contentShape(Capsule())
                }
                .buttonStyle(.korePlain)
            }
        }
    }

    /// task-filters-menu.tsx: the All view's buckets, Show archived tasks,
    /// priority and due, and the open tasks' tags (each writes `#tag` into
    /// the search, so the filter stays visible). Lit while one is on.
    private var filterMenu: some View {
        Menu {
            if view == .all {
                Section("Tasks") {
                    bucket("Pinned tasks", \.pinned)
                    bucket("Current tasks", \.current)
                    bucket("Overdue tasks", \.overdue)
                    bucket("Upcoming tasks", \.upcoming)
                    bucket("Other tasks", \.other)
                }
            }
            bucket("Show archived tasks", \.archived)
            Divider()
            Picker("Priority", selection: $priorityFilter) {
                Text("Any priority").tag("any"); Text("High").tag("high"); Text("Medium or higher").tag("medium")
            }
            Picker("Due", selection: $dueFilter) {
                Text("Any date").tag("any"); Text("With a date").tag("dated"); Text("No date").tag("undated")
            }
            let tags = current.tags.prefix(12)
            if !tags.isEmpty {
                Section("Tags") {
                    ForEach(Array(tags), id: \.self) { entry in
                        Toggle("#\(entry.tag)  \(entry.count)", isOn: Binding(get: { hasTag(entry.tag) }, set: { _ in toggleTag(entry.tag) }))
                    }
                }
            }
            if filtered {
                Divider()
                Button("Clear filters") { priorityFilter = "any"; dueFilter = "any"; filters = TaskFilters() }
            }
        } label: {
            KoreIcon(name: "Sliders", size: 16)
                .foregroundStyle(filtered ? MacTokens.accent : MacTokens.textSecondary)
                .frame(width: 32, height: 32)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .iconHelp("Task filters")
    }

    private var filtered: Bool { priorityFilter != "any" || dueFilter != "any" || filters != TaskFilters() }

    private func bucket(_ title: String, _ key: WritableKeyPath<TaskFilters, Bool>) -> some View {
        Toggle(title, isOn: Binding(get: { filters[keyPath: key] }, set: { filters[keyPath: key] = $0 }))
    }

    private func hasTag(_ tag: String) -> Bool {
        filter.split(separator: " ").contains { $0.lowercased() == "#" + tag.lowercased() }
    }

    /// Adds or takes `#tag` out of the search, opening the field so it shows.
    private func toggleTag(_ tag: String) {
        var words = filter.split(separator: " ").map(String.init)
        if hasTag(tag) { words.removeAll { $0.lowercased() == "#" + tag.lowercased() } } else { words.append("#" + tag) }
        filter = words.joined(separator: " ")
        searching = !filter.isEmpty || searching
    }

    private static let tagPattern = try! NSRegularExpression(pattern: #"(?:^|\s)#([^\s#\[\]]+)"#)

    /// The tags open tasks carry, most used first.
    struct TagCount: Hashable { let tag: String; var count: Int }

    static func tagCounts(_ tasks: [TaskItem]) -> [TagCount] {
        var counts: [String: TagCount] = [:]
        for task in tasks {
            let text = task.text as NSString
            for match in tagPattern.matches(in: task.text, range: NSRange(location: 0, length: text.length)) {
                let tag = text.substring(with: match.range(at: 1))
                counts[tag.lowercased(), default: TagCount(tag: tag, count: 0)].count += 1
            }
        }
        return counts.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.tag < $1.tag }
    }

    /// Every open task, for the header's count.
    private var openCount: Int { current.open }

    /// A new task lands at the end of today's daily note, as Tauri's quick add.
    private func addTask() {
        let words = draft.trimmingCharacters(in: .whitespaces)
        adding = false
        draft = ""
        guard !words.isEmpty else { return }
        let path = store.daily.path(for: Date())
        let quick = QuickTask.parse(words)
        Task {
            _ = await store.addTask(words: quick.words.isEmpty ? words : quick.words, due: quick.due, time: quick.time, priority: quick.priority, to: path)
            await store.loadTasks()
        }
    }

    private var groups: [TaskGroup] { page.groups(narrowing, in: current) }

    private func rollDay() {
        let day = Calendar.current.startOfDay(for: Date())
        if day != today { today = day }
    }

    private struct CompletedLoad: Equatable { let revision: Int, needed: Bool }

    private func groups(for view: TaskView) -> [TaskGroup] { current.byView[view] ?? [] }

    /// The motion demo's tick (`-KoreMotionDemo` only): the first open task.
    private func demoTick() {
        guard let task = groups.flatMap(\.tasks).first(where: { !$0.checked && !ticking.contains($0.id) }) else { return }
        toggle(task)
    }

    private func toggle(_ task: TaskItem) {
        if !task.checked { MacAppearance.knock() }
        withAnimation(MacTokens.bouncy) { _ = ticking.insert(task.id) }
        settling += 1
        Task {
            _ = await store.toggle(task)
            try? await Task.sleep(for: .milliseconds(450))
            await store.loadTasks()
            ticking.remove(task.id)
            try? await Task.sleep(for: .milliseconds(400))
            settling -= 1
        }
    }
}

/// A group's head: its icon and name; Overdue reads red, Today accent.
private struct GroupHeader: View {
    let group: TaskGroup
    var add: () -> Void = {}
    @State private var hovering = false
    @Environment(MacSession.self) private var session

    var body: some View {
        Button {
            if let path = group.notePath { session.go(.note(path)) }
        } label: {
            HStack(spacing: MacTokens.space3) {
                KoreIcon(name: icon, size: 16)
                // A section label: secondary, count after a space (§5).
                HStack(spacing: MacTokens.space1) {
                    Text(group.title).foregroundStyle(group.title == "Overdue" ? MacTokens.destructive : MacTokens.textSecondary)
                    Text("\(group.tasks.count)").foregroundStyle(MacTokens.textMuted).monospacedDigit()
                }
                .font(MacTokens.row)
                Spacer()
                if group.title == "Today" {
                    Button(action: add) {
                        HStack(spacing: MacTokens.space1) {
                            KoreIcon(name: "Plus", size: 12)
                            Text("Add")
                        }
                        .font(MacTokens.row)
                        .foregroundStyle(MacTokens.accent)
                    }
                    .buttonStyle(.korePlain)
                }
            }
            .foregroundStyle(tint)
            .frame(height: MacTokens.rowSingle + MacTokens.space2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
    }

    private var icon: String {
        switch group.title {
        case "Overdue": "AlarmClock"
        case "Today": "Star"
        case "Upcoming": "CalendarDays"
        default: group.notePath == nil ? "CalendarDays" : (group.pinned ? "Pin" : "Note")
        }
    }

    private var tint: Color {
        switch group.title {
        case "Overdue": MacTokens.destructive
        case "Today": MacTokens.accent
        default: MacTokens.text
        }
    }
}

struct TaskRow: View {
    let task: TaskItem
    let done: Bool
    let toggle: () -> Void
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var hovering = false
    @State private var editing = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: MacTokens.space3) {
            Button(action: toggle) {
                ZStack {
                    Circle().strokeBorder(done ? .clear : MacTokens.textSecondary, lineWidth: 1.25)
                    if done {
                        // The tick lands: the disc fills and the check grows into it.
                        ZStack {
                            Circle().fill(MacTokens.accentFill)
                            KoreIcon(name: "Check", size: 12).foregroundStyle(MacTokens.textOnAccent)
                        }
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
                .frame(width: 16, height: 16)
                .contentShape(Circle())
            }
            .buttonStyle(KorePress(scale: 0.88))
            .onFirstTextLine(MacTokens.textXs)
            Text(task.words.isEmpty ? task.text : task.words)
                .font(MacTokens.row)
                .foregroundStyle(done ? MacTokens.textMuted : MacTokens.text)
                .strikethrough(done, color: MacTokens.textMuted)
            if task.priority > 0, !done { PriorityFlag(priority: task.priority) }
            if let due = task.due { DueChip(due: due, done: done) }
            if let time = task.dueTime, !done { Text(time).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).monospacedDigit() }
            Spacer(minLength: MacTokens.space4)
            Button { session.go(.note(task.notePath)) } label: {
                HStack(spacing: MacTokens.space1) {
                    KoreIcon(name: "Note", size: 12)
                    Text(source).lineLimit(1)
                }
                .font(MacTokens.font(MacTokens.text2xs))
                .foregroundStyle(MacTokens.textMuted)
            }
            .buttonStyle(.korePlain)
            .help(store.note(for: task).displayTitle)
        }
        .padding(.leading, CGFloat(task.depth) * MacTokens.space6)
        .frame(minHeight: MacTokens.rowSingle)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { editing = true }
        .contextMenu { TaskMenu(task: task) { editing = true } }
        .koreDialog(isPresented: $editing) { TaskEditor(task: task) { editing = false } }
    }

    /// The task's note: a daily note reads as its short date (`Dec 9`).
    private var source: String {
        let note = store.note(for: task)
        if let day = MacSession.dayFormatter.date(from: note.title) { return day.formatted(.dateTime.month(.abbreviated).day()) }
        return note.displayTitle
    }

}

/// A task's due date as a chip ("Fri, Dec 11"), red once it is past, as
/// the note's date chips and the iPhone read (mock "Tasks").
struct DueChip: View {
    let due: Date
    var done = false

    var body: some View {
        let overdue = !done && Calendar.current.startOfDay(for: due) < Calendar.current.startOfDay(for: Date())
        Text(due.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
            .font(MacTokens.meta)
            .foregroundStyle(overdue ? MacTokens.destructive : MacTokens.textSecondary)
            .padding(.horizontal, MacTokens.space2)
            .frame(height: 20)
            .background(Capsule().fill(overdue ? MacTokens.destructive.opacity(0.12) : MacTokens.surfaceHover))
    }
}

/// The quick-add line: Return writes the task, Escape drops it.
private struct NewTaskField: View {
    @Binding var text: String
    let commit: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            Circle().strokeBorder(MacTokens.textMuted, lineWidth: 1.25).frame(width: 16, height: 16)
            // KeyField: SwiftUI focus on appear is dropped inside a kept page.
            KeyField(text: $text, placeholder: "New task", size: MacTokens.textXs, weight: .regular,
                     accessibilityLabel: "New task", submit: commit, cancel: cancel)
        }
        .frame(height: MacTokens.rowSingle)
    }
}
