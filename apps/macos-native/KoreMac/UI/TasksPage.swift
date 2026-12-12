import SwiftUI

/// Tasks (Tauri's tasks page): Today, Upcoming, Inbox, All and Done as
/// chips, the tasks grouped as Kore groups them (the shared `TaskView`).
/// A click on the round box ticks it in its note.
struct TasksPage: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @AppStorage("kore.mac.tasksView") private var viewName = TaskView.all.rawValue
    @State private var ticking: Set<String> = []

    private var view: TaskView { TaskView(rawValue: viewName) ?? .all }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacTokens.space6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Tasks")
                        .font(MacTokens.font(MacTokens.textSubject, .semibold))
                        .foregroundStyle(MacTokens.text)
                    Spacer()
                }
                HStack(spacing: MacTokens.space2) {
                    ForEach([TaskView.today, .upcoming, .inbox, .all, .done]) { v in
                        Chip(icon: v.icon, label: v.title, selected: v == view) { viewName = v.rawValue }
                    }
                }
                let groups = self.groups
                if groups.isEmpty && store.tasks != nil {
                    EmptyState(icon: "Checklist", title: view == .done ? "Nothing done yet" : "All clear",
                               detail: "Type [] in any note to add a task.")
                }
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 2) {
                        Button {
                            if let path = group.notePath { session.go(.note(path)) }
                        } label: {
                            Text(group.title)
                                .font(MacTokens.font(MacTokens.textXs, .semibold))
                                .foregroundStyle(MacTokens.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, MacTokens.space3)
                        .padding(.bottom, MacTokens.space1)
                        ForEach(group.tasks) { task in
                            TaskRow(task: task, done: task.checked || ticking.contains(task.id)) { toggle(task) }
                        }
                    }
                }
            }
            .padding(.horizontal, MacTokens.space8)
            .padding(.vertical, MacTokens.space6)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .task(id: store.revision) {
            await store.loadTasks()
            await store.loadCompletedTasks()
        }
    }

    private var groups: [TaskGroup] {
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
                    Circle().strokeBorder(done ? .clear : MacTokens.textMuted, lineWidth: 1.5)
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
            Text(task.words.isEmpty ? task.text : task.words)
                .font(MacTokens.font(MacTokens.textSm))
                .foregroundStyle(done ? MacTokens.textMuted : MacTokens.text)
                .strikethrough(done, color: MacTokens.textMuted)
            Spacer(minLength: MacTokens.space4)
            if let due = task.due {
                Text(RelativeDay.label(due))
                    .font(MacTokens.font(MacTokens.text2xs, .medium))
                    .foregroundStyle(due < Calendar.current.startOfDay(for: Date()) ? MacTokens.destructive : MacTokens.accentSoftText)
                    .padding(.horizontal, MacTokens.space2)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(MacTokens.accentSoft))
            }
            Button(store.note(for: task).displayTitle) { session.go(.note(task.notePath)) }
                .buttonStyle(.plain)
                .font(MacTokens.font(MacTokens.text2xs))
                .foregroundStyle(MacTokens.textMuted)
                .lineLimit(1)
        }
        .padding(.leading, MacTokens.space3 + CGFloat(task.depth) * MacTokens.space6)
        .padding(.trailing, MacTokens.space3)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
        .onHover { hovering = $0 }
    }
}

/// A round chip: Kore's pill with an icon, selected as a surface step.
struct Chip: View {
    let icon: String
    let label: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                KoreIcon(name: icon, size: 14)
                Text(label).font(MacTokens.font(MacTokens.textXs, .medium))
            }
            .foregroundStyle(selected ? MacTokens.text : MacTokens.textSecondary)
            .padding(.horizontal, MacTokens.space3)
            .frame(height: 28)
            .background(Capsule().fill(selected ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
