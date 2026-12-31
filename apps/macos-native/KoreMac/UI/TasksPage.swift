import SwiftUI

/// Tasks (Tauri's tasks page): Inbox, Today, Upcoming, Projects, All and
/// Done as one segmented pill with their counts, then the tasks grouped as
/// Kore groups them (the shared `TaskView`), each group under its icon:
/// Overdue in red, Today in the accent. A click on the round box ticks it
/// in its note; the note chip on the right opens the note. A click on the
/// row selects it and edits its words in place, ⌘ and ⇧ select more, and
/// the keys and the bar at the foot act on the selection (`TaskDesk`). A
/// task an agent has a part in opens on what was said (`TaskThreadPanel`).
struct TasksPage: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @AppStorage("kore.mac.tasksView") private var viewName = TaskView.today.rawValue
    @State private var desk = TaskDesk()
    @State private var searching = false
    @State private var filterSpot = MenuAnchor.Spot()
    @State private var filter = ""
    /// The new-task line, while it is open.
    @State private var adding: NewTaskPlace?
    @State private var draft = ""
    /// When `g` was typed: a view's letter goes to it for a moment.
    @State private var awaitedView = Date.distantPast
    @AppStorage("kore.mac.tasksLayout") private var layout = "list"
    @AppStorage("kore.mac.tasksPriority") private var priorityFilter = "any"
    @AppStorage("kore.mac.tasksDue") private var dueFilter = "any"
    /// The All view's buckets and Show archived (task-filters-menu), the
    /// iPhone's key: the two apps keep the same filters.
    @AppStorage("kore.tasks.filters") private var filters = TaskFilters()
    /// Whose tasks show.
    @AppStorage("kore.tasks.person") private var person = TaskPerson.everyone
    /// The agents' tasks nobody started are shown one by one.
    @State private var unfolded = false
    /// Too narrow for each row's note beside who has it.
    @State private var narrow = false

    private var view: TaskView { TaskView(rawValue: viewName) ?? .today }
    /// Shared by every Tasks page: opening it again draws from the last lists.
    @MainActor private static let listing = TaskListing()
    /// This page's search over its view: another pane keeps its own.
    @State private var page = TaskListing.Page()

    private var current: TaskListing {
        let daily = store.daily
        let source = TaskListing.Source(store: ObjectIdentifier(store), tasks: store.tasksVersion, notes: store.notesVersion,
                                        filters: filters, person: person, day: session.clock.today, daily: daily.folder + "|" + daily.format)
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
        let groups = self.groups
        ScrollViewReader { scroll in
            list(groups)
                // The bar floats over the foot: the last row scrolls clear of it.
                .safeAreaPadding(.bottom, desk.selection.isEmpty ? 0 : MacTokens.space12)
                .onChange(of: desk.selection.active) { _, row in if let row, desk.selection.contains(row) { scroll.scrollTo(row) } }
                .background(TaskKeyWatch { event, editing in press(event, editing: editing, in: groups) })
        }
        .onChange(of: Shown(version: page.version, unfolded: unfolded), initial: true) { _, _ in
            desk.attach(store, session)
            desk.show(groups.flatMap(rows(of:)))
        }
        .koreDialog(item: Binding(get: { desk.edited }, set: { desk.edited = $0 })) { task in TaskEditor(task: task) { desk.edited = nil } }
        .onGeometryChange(for: Bool.self) { $0.size.width < 640 } action: { narrow = $0 }
        .koreActionBar(key: desk.selection.isEmpty ? nil : desk.selection.count) { TaskBar(count: desk.selection.count, desk: desk) }
    }

    private func list(_ groups: [TaskGroup]) -> some View {
        let people = current.people, agents = people.agents
        return PageScroll {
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
                        StripButton(icon: "Plus", help: "New task") { adding = NewTaskPlace() }
                            .accessibilityIdentifier("tasks.new")
                    }
                }
                .frame(height: MacTokens.pageBar)
                if searching { FilterField(text: $filter, placeholder: "Search or #tag…", width: 220).padding(.bottom, MacTokens.space2) }
                HStack(spacing: MacTokens.space2) {
                    ScrollView(.horizontal) { views }
                        .scrollIndicators(.never)
                    if !people.isEmpty { TaskPersonChip(person: $person, filters: $filters, people: people) }
                }
                .padding(.bottom, MacTokens.space2)
                if let adding, adding.row.map({ desk.shows($0) }) != true { newTaskLine }
                if groups.isEmpty && store.tasks != nil {
                    if !filter.trimmingCharacters(in: .whitespaces).isEmpty {
                        EmptyState(icon: "SearchOff", title: "No matches", detail: "Try another word or tag, or clear the search.")
                    } else if person != .everyone {
                        EmptyState(icon: "Checklist", title: person == .you ? "Nothing for you here" : "Nothing for \(person.shownName) here",
                                   detail: "Choose Everyone to see the other tasks.")
                    } else if view == .done {
                        EmptyState(icon: "Checklist", title: "Nothing done yet", detail: "A checkbox in any note becomes a task here.")
                    } else {
                        EmptyState(icon: "Checklist", title: "No tasks to show", detail: "A checkbox in any note becomes a task here.",
                                   action: ("Add a task", { adding = NewTaskPlace() }))
                    }
                }
                if layout == "board" {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: MacTokens.space3) {
                            ForEach(groups) { group in
                                VStack(alignment: .leading, spacing: 0) {
                                    GroupHeader(group: group, count: count(of: group)) { adding = NewTaskPlace() }
                                    ForEach(rows(of: group)) { row($0, in: group, agents: agents) }
                                    fold(group)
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
                            GroupHeader(group: group, count: count(of: group)) { adding = NewTaskPlace() }
                                .padding(.top, MacTokens.space3)
                            ForEach(rows(of: group)) { row($0, in: group, agents: agents) }
                                .padding(.bottom, 2)
                            fold(group)
                        }
                    }
                }
            }
            .padding(.bottom, MacTokens.space8)
            .pageColumn(816)
            // A ticked task leaves and the rows below close the gap. Only a
            // tick animates: the list loading on open (or a vault change)
            // lands at once, since animating it resolved every row's colours
            // frame by frame (the page's slowest first turn in the bench).
            .animation(desk.settling == 0 ? nil : MacTokens.snappy, value: store.tasksVersion)
            .onReceive(NotificationCenter.default.publisher(for: .koreDemoTick)) { _ in demoTick() }
        }
        // The tick's own write comes back here at once: its row stays until it was seen.
        .task(id: store.revision) { if await desk.ticksSeen() { await store.loadTasks() } }
        // Ticked tasks load for Done or Show archived only, as on iPhone.
        .task(id: CompletedLoad(revision: store.revision, needed: view == .done || filters.archived)) {
            if view == .done || filters.archived, await desk.ticksSeen() { await store.loadCompletedTasks() }
        }
    }

    /// The views as filled chips, the active one in the accent's soft tone
    /// (§4 active filter chips), each with its count.
    private var views: some View {
        HStack(spacing: MacTokens.space2) {
            ForEach(TaskView.allCases) { v in
                let count = v == .done ? 0 : groups(for: v).reduce(0) { $0 + $1.count }
                let on = v == view
                Button { show(v) } label: {
                    TaskChipLabel(title: v.title, count: count, tone: on ? .active : .plain)
                }
                .buttonStyle(.korePlain)
            }
        }
    }

    /// task-filters-menu.tsx: the All view's buckets, Show archived tasks,
    /// priority and due, and the open tasks' tags (each writes `#tag` into
    /// the search, so the filter stays visible). Lit while one is on.
    private var filterMenu: some View {
        Button { openFilters() } label: {
            KoreIcon(name: "Sliders", size: 16)
                .foregroundStyle(filtered ? MacTokens.accent : MacTokens.textSecondary)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .background(MenuAnchor(spot: filterSpot))
        .iconHelp("Task filters  ⇧⌘E")
        .accessibilityIdentifier("tasks.filters")
    }

    /// The click and ⇧⌘E open the same menu: SwiftUI's own `Menu` has no way
    /// to be opened by a key.
    private func openFilters() { filterSpot.pop(NSHostingMenu(rootView: filterItems)) }

    @ViewBuilder private var filterItems: some View {
        if view == .all {
            Section("Tasks") {
                bucket("Pinned tasks", \.pinned)
                bucket("Current tasks", \.current)
                bucket("Overdue tasks", \.overdue)
                bucket("Upcoming tasks", \.upcoming)
                bucket("Other tasks", \.other)
            }
        }
        bucket("Checkboxes in notes", \.checkboxes)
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
            Button("Clear filters") { priorityFilter = "any"; dueFilter = "any"; filters = TaskFilters(); person = .everyone }
        }
    }

    private var filtered: Bool { priorityFilter != "any" || dueFilter != "any" || filters != TaskFilters() || person != .everyone }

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

    /// The open tasks the page can list, for the header's count.
    private var openCount: Int { current.open }

    private func show(_ view: TaskView) {
        desk.clear()
        withAnimation(MacTokens.snappy) { viewName = view.rawValue }
    }

    // MARK: Rows

    /// One just ticked is still on screen, and no longer counted.
    private func count(of group: TaskGroup) -> Int { group.count - (group.tasks + group.folded).count { task in desk.ticking[task.id].map { $0 != task.checked } ?? false } }

    /// What the list shows of `group`: its folded tasks once they are opened.
    private func rows(of group: TaskGroup) -> [TaskItem] { unfolded ? group.tasks + group.folded : group.tasks }

    @ViewBuilder private func row(_ task: TaskItem, in group: TaskGroup, agents: [String]) -> some View {
        TaskRow(task: task, done: desk.ticking[task.id] ?? task.checked, selected: desk.selection.contains(task.id),
                editing: desk.editing?.id == task.id, opened: desk.opened == task.id,
                context: TaskRow.Context(agents: agents, showsDay: group.id != "today", room: layout == "board" ? .card : narrow ? .narrow : .wide), desk: desk)
        if adding?.row == task.id { newTaskLine }
    }

    @ViewBuilder private func fold(_ group: TaskGroup) -> some View {
        if !group.folded.isEmpty {
            TaskFoldRow(tasks: group.folded, open: unfolded) { withAnimation(MacTokens.snappy) { unfolded.toggle() } }
        }
    }

    // MARK: New task

    /// Where a new task is typed and which note takes it: at the top for
    /// today's daily, or under the row Return was pressed on.
    private struct NewTaskPlace {
        var path: String?
        var row: TaskItem.ID?
    }

    private var newTaskLine: some View {
        VStack(alignment: .leading, spacing: 0) {
            NewTaskField(text: $draft, commit: addTask, cancel: { adding = nil; draft = "" })
            QuickTaskHint(task: QuickTask.parse(draft))
        }
    }

    /// The new task lands at the end of its note, as Tauri's quick add. Under
    /// a row the line stays for the next one, until Return on an empty line.
    private func addTask() {
        let words = draft.trimmingCharacters(in: .whitespaces)
        let path = adding?.path ?? store.daily.path(for: Date())
        if words.isEmpty || adding?.row == nil { adding = nil }
        draft = ""
        guard !words.isEmpty else { return }
        let quick = QuickTask.parse(words)
        Task {
            _ = await store.addTask(words: quick.words.isEmpty ? words : quick.words, due: quick.due, time: quick.time, priority: quick.priority, to: path)
            await store.loadTasks()
        }
    }

    /// The note a task added beside `task` joins (insertTargetForBucket):
    /// its own where the list follows the notes, today's daily among today's,
    /// none among overdue and upcoming ones, which come from many notes.
    private func notePath(beside task: TaskItem, in groups: [TaskGroup]) -> String? {
        if view == .inbox || view == .projects { return task.notePath }
        guard let group = groups.first(where: { rows(of: $0).contains { $0.id == task.id } }) else { return nil }
        if group.notePath != nil { return task.notePath }
        return ["today", "current"].contains(group.id) ? store.daily.path(for: Date()) : nil
    }

    // MARK: Keys

    /// How long `g` waits for its view.
    private static let viewWait: TimeInterval = 1.5

    private func press(_ event: NSEvent, editing: Bool, in groups: [TaskGroup]) -> Bool {
        let context = TaskKey.Context(editing: editing, selected: desk.selection.count, emptied: desk.emptied,
                                      awaitsView: Date().timeIntervalSince(awaitedView) < Self.viewWait, onControls: desk.onControls)
        if awaitedView != .distantPast { awaitedView = .distantPast }
        guard let key = TaskKey(keyCode: event.keyCode, letter: event.charactersIgnoringModifiers ?? "", flags: event.modifierFlags, context: context) else { return false }
        switch key {
        case .move(let step, let extending): desk.move(step, extending: extending)
        case .selectAll: desk.selectAll()
        case .open: desk.toggleSelected()
        case .clear where desk.opened != nil: desk.close()
        case .clear:
            guard !desk.selection.isEmpty || !filter.isEmpty else { return false }
            desk.cancel()
            filter = ""
        case .complete: desk.completeSelection()
        case .remove: desk.removeSelection()
        case .removeEmpty: desk.removeEmptied()
        case .convertToBullet: desk.convertSelection()
        case .cyclePriority: desk.cycleSelectionPriority()
        case .schedule: desk.open(.schedule)
        case .moveTo: desk.open(.move)
        case .add: addBesideActive(in: groups)
        case .quickAdd: adding = NewTaskPlace()
        case .filters: openFilters()
        case .awaitView: awaitedView = Date()
        case .show(let view): show(view)
        }
        return true
    }

    /// Return: the words typed are kept and the next task is typed under the
    /// active row, or at the top when none is selected.
    private func addBesideActive(in groups: [TaskGroup]) {
        guard let id = desk.selection.active, let task = desk.selected.first(where: { $0.id == id }) else {
            adding = NewTaskPlace()
            return
        }
        let path = notePath(beside: task, in: groups)
        desk.clear()
        if let path { adding = NewTaskPlace(path: path, row: id) }
    }

    private var groups: [TaskGroup] { page.groups(narrowing, in: current) }

    private struct Shown: Equatable { let version: Int, unfolded: Bool }

    private struct CompletedLoad: Equatable { let revision: Int, needed: Bool }

    private func groups(for view: TaskView) -> [TaskGroup] { current.byView[view] ?? [] }

    /// The motion demo's tick (`-KoreMotionDemo` only): the first open task.
    private func demoTick() {
        guard let task = groups.flatMap(\.tasks).first(where: { !$0.checked && !$0.waitsForApproval && desk.ticking[$0.id] == nil }) else { return }
        desk.tick(task)
    }
}

/// What the selection can do (the tasks toolbar's Schedule, Priority and
/// Convert to bullet, with their count), in the bar tables use.
private struct TaskBar: View {
    let count: Int
    let desk: TaskDesk

    var body: some View {
        RowSelectionBar(count: count, clear: { desk.clear() }) {
            SelectionAction("Schedule (\(count))", action: { desk.open(.schedule) }) { SelectionActionLabel(icon: "CalendarClock", text: "Schedule") }
            SelectionAction("Priority (\(count))", action: { desk.cycleSelectionPriority() }) { SelectionActionLabel(icon: "Flag", text: "Priority") }
            SelectionAction("Move to… (\(count))", action: { desk.open(.move) }) { SelectionActionLabel(icon: "FolderMove", text: "Move to…") }
            SelectionAction("Convert to bullet (\(count))", action: { desk.convertSelection() }) { SelectionActionLabel(icon: "List", text: "Convert to bullet") }
        }
    }
}

/// A group's head: its icon and name; Overdue reads red, Today and what
/// waits for an ok accent.
private struct GroupHeader: View {
    let group: TaskGroup
    let count: Int
    var add: () -> Void = {}
    @Environment(MacSession.self) private var session

    var body: some View {
        Button {
            if let path = group.notePath { session.go(.note(path)) }
        } label: {
            HStack(spacing: MacTokens.space3) {
                if waits { TaskMark(state: .waiting) } else { KoreIcon(name: icon, size: 16) }
                // A section label: secondary, count after a space (§5).
                HStack(spacing: MacTokens.space1) {
                    Text(group.title).foregroundStyle(group.title == "Overdue" ? MacTokens.destructive : MacTokens.textSecondary)
                    Text("\(count)").foregroundStyle(MacTokens.textMuted).monospacedDigit().contentTransition(.numericText(value: Double(count)))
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
        .accessibilityIdentifier("tasks.group.\(group.id)")
    }

    private var waits: Bool { group.id == "approve" }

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
            .background(Capsule().fill(overdue ? Color(nsColor: MacTokens.destructiveWashNS) : MacTokens.surfaceHover))
    }
}

/// The quick-add line: Return writes the task, Escape drops it.
private struct NewTaskField: View {
    @Binding var text: String
    let commit: () -> Void
    let cancel: () -> Void
    @Environment(VaultStore.self) private var store

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            Circle().strokeBorder(MacTokens.textMuted, lineWidth: 1.25).frame(width: 16, height: 16)
            // KeyField: SwiftUI focus on appear is dropped inside a kept page.
            KeyField(text: $text, placeholder: "New task", size: MacTokens.textXs, weight: .regular,
                     accessibilityLabel: "New task", submit: commit, cancel: cancel, suggests: store)
        }
        .frame(height: MacTokens.rowSingle)
    }
}
