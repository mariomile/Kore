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

    var body: some View {
        let listed = store.tasks ?? []
        let typed = query.trimmingCharacters(in: .whitespaces)
        let tasks = (listed.filter { ticked[$0.id] == nil } + ticked.values)
            .filter { !hidden.contains($0.id) && (typed.isEmpty || $0.text.localizedStandardContains(typed) || $0.noteTitle.localizedStandardContains(typed)) }
        List {
            ForEach(Self.stable(Self.groups(tasks), order: order), id: \.path) { group in
                Section {
                    ForEach(group.tasks) { task in
                        TaskRow(task: task, ticked: ticked[task.id] != nil) {
                            tick(task)
                        } open: {
                            Perf.shared.begin("note_open")
                            openNote(store.note(for: task))
                        }
                        .listRowInsets(EdgeInsets(top: 0, leading: Tokens.space1, bottom: 0, trailing: Tokens.space1))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color(token: Tokens.surface))
                    }
                } header: {
                    Button {
                        Perf.shared.begin("note_open")
                        openNote(store.note(for: group.tasks[0]))
                    } label: {
                        HStack(spacing: Tokens.space1) {
                            Text(Self.heading(group.title))
                                .lineLimit(1)
                            KoreIcon(name: "ChevronRight", size: 14)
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
        .scrollDismissesKeyboard(.immediately)
        // Kore's Tasks opens on its search pill, no big title.
        .safeAreaInset(edge: .top, spacing: 0) {
            SearchPill(placeholder: "Search tasks…", text: $query)
                .padding(.horizontal, Tokens.space4)
                .padding(.top, Tokens.space2)
                .padding(.bottom, Tokens.space2)
                .background(Color(token: Tokens.surfaceApp))
        }
        .overlay {
            if store.tasks != nil, tasks.isEmpty {
                if typed.isEmpty {
                    EmptyState(title: "Nothing left to do", icon: "CheckCircle", message: "Open to-dos from every note gather here.")
                } else {
                    EmptyState(title: "No tasks match", icon: "SearchOff", message: "No open task mentions “\(typed)”.")
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let undoable {
                GlassToast(text: "Done: \(undoable.text)", icon: "CheckCircle", action: ("Undo", { undo(undoable) }))
                    .id(undoable.id)
            }
        }
        .navigationTitle("Tasks")
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: NoteSummary.self) { NoteEditorScreen(note: $0).id($0.path) }
        .sensoryFeedback(.success, trigger: done)
        .sensoryFeedback(.warning, trigger: stale)
        // A save anywhere (an edit, a tick) can add or remove tasks.
        .task(id: store.revision) { await store.loadTasks() }
        .onAppear {
            Perf.shared.end("tasks_open")
            order = Self.rank(store.tasks)
        }
        .onChange(of: store.tasks) { _, tasks in
            if order.isEmpty { order = Self.rank(tasks) }
        }
    }

    private func tick(_ task: TaskItem) {
        let undo = ticked[task.id] != nil
        withAnimation(.snappy) { ticked[task.id] = undo ? nil : task }
        if !undo { done += 1 }
        Task {
            guard await store.toggle(task) else {
                ticked[task.id] = nil
                stale += 1
                return
            }
            guard !undo else { return }
            try? await Task.sleep(for: .milliseconds(900))
            // Still ticked after the pause: let it go.
            guard ticked[task.id] != nil else { return }
            withAnimation(.snappy) {
                hidden.insert(task.id)
                ticked[task.id] = nil
                undoable = task
            }
            try? await Task.sleep(for: .seconds(4))
            if undoable?.id == task.id { withAnimation(.snappy) { undoable = nil } }
        }
    }

    /// Puts a task that already left back: unticks it in its file.
    private func undo(_ task: TaskItem) {
        withAnimation(.snappy) { undoable = nil }
        Task {
            guard await store.toggle(task) else { stale += 1; return }
            withAnimation(.snappy) { _ = hidden.remove(task.id) }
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

    struct Group { let path: String; let title: String; let tasks: [TaskItem] }

    static func rank(_ tasks: [TaskItem]?) -> [String: Int] {
        guard let tasks else { return [:] }
        return Dictionary(groups(tasks).enumerated().map { ($1.path, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// Groups already on screen keep their place; a note that gained its
    /// first open task since goes on top, as the newest.
    static func stable(_ groups: [Group], order: [String: Int]) -> [Group] {
        guard !order.isEmpty else { return groups }
        return groups.enumerated()
            .sorted { (order[$0.element.path] ?? -1, $0.offset) < (order[$1.element.path] ?? -1, $1.offset) }
            .map(\.element)
    }

    /// Tasks arrive newest note first; one group per note in that order,
    /// tasks in file order inside it.
    static func groups(_ tasks: [TaskItem]) -> [Group] {
        var order: [String] = []
        var byPath: [String: [TaskItem]] = [:]
        for task in tasks {
            if byPath[task.notePath] == nil { order.append(task.notePath) }
            byPath[task.notePath, default: []].append(task)
        }
        return order.map { path in
            let items = (byPath[path] ?? []).sorted { $0.offset < $1.offset }
            return Group(path: path, title: items.first?.noteTitle ?? path, tasks: items)
        }
    }
}

struct TaskRow: View {
    let task: TaskItem
    let ticked: Bool
    let toggle: () -> Void
    let open: () -> Void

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
                Text(task.text.isEmpty ? "Untitled task" : task.text)
                    .font(.inter(16))
                    .foregroundStyle(Color(token: ticked ? Tokens.textMuted : Tokens.text))
                    .strikethrough(ticked, color: Color(token: Tokens.textMuted))
                    .lineLimit(3)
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
