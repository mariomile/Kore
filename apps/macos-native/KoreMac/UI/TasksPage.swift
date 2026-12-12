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
    @State private var searching = false
    @State private var filter = ""

    private var view: TaskView { TaskView(rawValue: viewName) ?? .today }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Tasks")
                    .font(MacTokens.font(MacTokens.textBase, .semibold))
                    .foregroundStyle(MacTokens.text)
                    .padding(.top, MacTokens.space4)
                    .padding(.bottom, MacTokens.space2)
                ScrollView(.horizontal) { views }
                    .scrollIndicators(.never)
                HStack(spacing: MacTokens.space1) {
                    if searching {
                        FilterField(text: $filter)
                    }
                    Spacer()
                    StripButton(icon: "Search", help: "Search tasks") { searching.toggle(); if !searching { filter = "" } }
                }
                .frame(height: 40)
                let groups = self.groups
                if groups.isEmpty && store.tasks != nil {
                    EmptyState(icon: "Checklist", title: view == .done ? "Nothing done yet" : "All clear",
                               detail: "Type [] in any note to add a task.")
                }
                ForEach(groups) { group in
                    GroupHeader(group: group)
                        .padding(.top, MacTokens.space3)
                    ForEach(group.tasks) { task in
                        TaskRow(task: task, done: task.checked || ticking.contains(task.id)) { toggle(task) }
                    }
                    .padding(.bottom, 2)
                }
            }
            .padding(.leading, NotesTable.inset)
            .padding(.trailing, NotesTable.trailing)
            .padding(.bottom, MacTokens.space8)
            .frame(maxWidth: 880, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: store.revision) {
            await store.loadTasks()
            await store.loadCompletedTasks()
        }
    }

    /// The segmented pill of views, each with its count.
    private var views: some View {
        HStack(spacing: 0) {
            ForEach(TaskView.allCases) { v in
                let count = v == .done ? 0 : groups(for: v).reduce(0) { $0 + $1.tasks.count }
                Button { withAnimation(MacTokens.swift) { viewName = v.rawValue } } label: {
                    HStack(spacing: 6) {
                        Text(v.title)
                            .foregroundStyle(v == view ? MacTokens.text : MacTokens.textSecondary)
                        if count > 0 {
                            Text("\(count)").foregroundStyle(MacTokens.textMuted).monospacedDigit()
                        }
                    }
                    .font(MacTokens.font(MacTokens.textSm, v == view ? .medium : .regular))
                    .padding(.horizontal, MacTokens.space3)
                    .frame(height: 26)
                    .background(Capsule().fill(v == view ? MacTokens.surface : .clear)
                        .shadow(color: .black.opacity(v == view ? 0.06 : 0), radius: 1, y: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Capsule().fill(MacTokens.surfaceHover))
    }

    private var groups: [TaskGroup] {
        let all = groups(for: view)
        let q = filter.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        return all.compactMap { group in
            var g = group
            g.tasks = group.tasks.filter { $0.text.localizedStandardContains(q) }
            return g.tasks.isEmpty ? nil : g
        }
    }

    private func groups(for view: TaskView) -> [TaskGroup] {
        let all = view == .done ? (store.completedTasks ?? []) : (store.tasks ?? [])
        return view.groups(all, layout: store.daily, pinned: Set(store.notes.filter(\.pinned).map(\.path)))
    }

    private func toggle(_ task: TaskItem) {
        withAnimation(MacTokens.swift) { _ = ticking.insert(task.id) }
        Task {
            _ = await store.toggle(task)
            try? await Task.sleep(for: .milliseconds(450))
            ticking.remove(task.id)
            await store.loadTasks()
        }
    }
}

/// A group's head: its icon and name; Overdue reads red, Today accent.
private struct GroupHeader: View {
    let group: TaskGroup
    @Environment(MacSession.self) private var session

    var body: some View {
        Button {
            if let path = group.notePath { session.go(.note(path)) }
        } label: {
            HStack(spacing: MacTokens.space3) {
                KoreIcon(name: icon, size: 16)
                Text(group.title).font(MacTokens.font(MacTokens.textSm, .medium))
                Spacer()
            }
            .foregroundStyle(tint)
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
        case "Today": MacTokens.text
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

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: MacTokens.space3) {
            Button(action: toggle) {
                ZStack {
                    Circle().strokeBorder(done ? .clear : MacTokens.textSecondary, lineWidth: 1.25)
                    if done {
                        Circle().fill(MacTokens.accentFill)
                        KoreIcon(name: "Check", size: 12).foregroundStyle(MacTokens.textOnAccent)
                    }
                }
                .frame(width: 16, height: 16)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            Text(Self.styled(task.words.isEmpty ? task.text : task.words, due: task.due))
                .font(MacTokens.font(MacTokens.textSm))
                .foregroundStyle(done ? MacTokens.textMuted : MacTokens.text)
                .strikethrough(done, color: MacTokens.textMuted)
            Spacer(minLength: MacTokens.space4)
            Button { session.go(.note(task.notePath)) } label: {
                HStack(spacing: MacTokens.space1) {
                    KoreIcon(name: "Note", size: 12)
                    Text(source).lineLimit(1)
                }
                .font(MacTokens.font(MacTokens.text2xs))
                .foregroundStyle(MacTokens.textMuted)
            }
            .buttonStyle(.plain)
            .help(store.note(for: task).displayTitle)
        }
        .padding(.leading, CGFloat(task.depth) * MacTokens.space6)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    /// The task's note: a daily note reads as its short date (`Dec 9`).
    private var source: String {
        let note = store.note(for: task)
        if let day = MacSession.dayFormatter.date(from: note.title) { return day.formatted(.dateTime.month(.abbreviated).day()) }
        return note.displayTitle
    }

    /// A due date written in the task reads in the accent, as a date link does.
    static func styled(_ words: String, due: Date?) -> AttributedString {
        var out = AttributedString(words)
        if let range = words.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression),
           let r = Range(range, in: out) {
            out[r].foregroundColor = MacTokens.accent
        }
        return out
    }
}
