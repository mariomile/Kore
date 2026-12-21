import AppKit
import SwiftUI

/// Quick Add's words read as Tauri's task-quick-add reads them: a day
/// ("today", "tomorrow", "friday", "next week", "oggi", "domani", a
/// YYYY-MM-DD), a time ("at 15", "alle 15:30", "3pm", "15:00") and a
/// priority ("p1", "!!" high, "p2", "!" medium) come out of the words.
struct QuickTask: Equatable {
    var words: String
    var due: Date?
    var time: String?
    var priority = 0

    static func parse(_ typed: String, now: Date = Date()) -> QuickTask {
        var text = " " + typed + " "
        var task = QuickTask(words: "")
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)

        func take(_ pattern: String) -> [String]? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
            let ns = text as NSString
            let groups = (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
            text = ns.replacingCharacters(in: m.range, with: " ")
            return groups
        }

        if take(#"(?<=\s)(?:p1|!!)(?=\s)"#) != nil { task.priority = 2 } else if take(#"(?<=\s)(?:p2|!)(?=\s)"#) != nil { task.priority = 1 }
        _ = take(#"(?<=\s)p[34](?=\s)"#)

        if let g = take(#"(?<=\s)(?:at|alle|@)\s*(\d{1,2})(?::(\d{2}))?\s*(am|pm)?(?=\s)"#) ?? take(#"(?<=\s)(\d{1,2}):(\d{2})\s*(am|pm)?(?=\s)"#) ?? take(#"(?<=\s)(\d{1,2})()\s*(am|pm)(?=\s)"#) {
            var hour = Int(g[1]) ?? 0
            let minute = Int(g[2]) ?? 0
            if g[3].lowercased() == "pm", hour < 12 { hour += 12 }
            if g[3].lowercased() == "am", hour == 12 { hour = 0 }
            if hour < 24, minute < 60 { task.time = String(format: "%02d:%02d", hour, minute) }
        }

        let days: [(String, Int)] = [
            ("today|oggi", 0), ("tomorrow|domani", 1), ("dopodomani", 2), ("next week|la prossima settimana|settimana prossima", 7),
        ]
        for (words, offset) in days where task.due == nil {
            if take(#"(?<=\s)(?:\#(words))(?=\s)"#) != nil { task.due = calendar.date(byAdding: .day, value: offset, to: today) }
        }
        if task.due == nil {
            let names = [["sunday", "domenica"], ["monday", "lunedì", "lunedi"], ["tuesday", "martedì", "martedi"],
                         ["wednesday", "mercoledì", "mercoledi"], ["thursday", "giovedì", "giovedi"],
                         ["friday", "venerdì", "venerdi"], ["saturday", "sabato"]]
            for (index, words) in names.enumerated() where task.due == nil {
                if take(#"(?<=\s)(?:next |on )?(?:\#(words.joined(separator: "|")))(?=\s)"#) != nil {
                    let weekday = calendar.component(.weekday, from: today) - 1
                    var ahead = (index - weekday + 7) % 7
                    if ahead == 0 { ahead = 7 }
                    task.due = calendar.date(byAdding: .day, value: ahead, to: today)
                }
            }
        }
        if task.due == nil, let g = take(#"(?<=\s)(\d{4}-\d{2}-\d{2})(?=\s)"#) { task.due = TypeLens.dayFormat.date(from: g[1]) }
        // A time alone is today's.
        if task.due == nil, task.time != nil { task.due = today }
        task.words = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return task
    }
}

/// What Quick Add read, under the line as it is typed.
struct QuickTaskHint: View {
    let task: QuickTask

    var body: some View {
        if task.due != nil || task.priority > 0 {
            HStack(spacing: MacTokens.space2) {
                if let due = task.due { DueChip(due: due) }
                if let time = task.time { Text(time).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).monospacedDigit() }
                if task.priority > 0 { PriorityFlag(priority: task.priority) }
            }
            .padding(.leading, 16 + MacTokens.space3)
        }
    }
}

/// A task's priority as its flag: high red, medium amber.
struct PriorityFlag: View {
    let priority: Int

    var body: some View {
        KoreIcon(name: "Flag", size: 12)
            .foregroundStyle(priority >= 2 ? MacTokens.destructive : MacTokens.warning)
            .help(priority >= 2 ? "High priority" : "Medium priority")
    }
}

/// A task's menu (task-row context menu): due date, priority, edit, delete.
struct TaskMenu: View {
    let task: TaskItem
    let edit: () -> Void
    let move: () -> Void
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session

    var body: some View {
        Button("Edit…", action: edit)
        Menu("Due") {
            Button("Today") { set(due: Calendar.current.startOfDay(for: Date())) }
            Button("Tomorrow") { set(due: Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))) }
            Button("Next week") { set(due: Calendar.current.date(byAdding: .day, value: 7, to: Calendar.current.startOfDay(for: Date()))) }
            if task.due != nil {
                Divider()
                Button("No date") { set(due: nil) }
            }
        }
        Menu("Priority") {
            ForEach([(2, "High"), (1, "Medium"), (0, "None")], id: \.0) { level, name in
                Toggle(name, isOn: Binding(get: { task.priority == level }, set: { _ in write(priority: level) }))
            }
        }
        Button("Move to…", action: move)
        Divider()
        Button("Open note") { session.go(.note(task.notePath)) }
        Button("Convert to bullet") { Task { _ = await store.convertTaskToBullet(task); await store.loadTasks() } }
        Divider()
        Button("Delete task", role: .destructive) { Task { _ = await store.removeTask(task); await store.loadTasks() } }
    }

    private func set(due: Date?) {
        Task {
            _ = await store.updateTask(task, text: task.editableWords, due: due, time: due == nil ? nil : task.dueTime, priority: task.priority)
            await store.loadTasks()
        }
    }

    private func write(priority: Int) {
        Task {
            _ = await store.updateTask(task, text: task.editableWords, due: task.due, time: task.dueTime, priority: priority)
            await store.loadTasks()
        }
    }
}

/// The task editor sheet (task-editor.tsx): words, due date and time, priority.
struct TaskEditor: View {
    let task: TaskItem
    let close: () -> Void
    @Environment(VaultStore.self) private var store
    @State private var words = ""
    @State private var hasDue = false
    @State private var due = Date()
    @State private var hasTime = false
    @State private var time = Date()
    @State private var priority = 0

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            Text("Edit task").font(MacTokens.headline).foregroundStyle(MacTokens.text)
            TextField("Task", text: $words).textFieldStyle(.roundedBorder).font(MacTokens.row)
            HStack(spacing: MacTokens.space3) {
                Toggle("Due", isOn: $hasDue).toggleStyle(.switch).controlSize(.small)
                if hasDue {
                    DatePicker("", selection: $due, displayedComponents: .date).labelsHidden()
                    Toggle("Time", isOn: $hasTime).toggleStyle(.switch).controlSize(.small)
                    if hasTime { DatePicker("", selection: $time, displayedComponents: .hourAndMinute).labelsHidden() }
                }
                Spacer(minLength: 0)
            }
            .font(MacTokens.row)
            Picker("Priority", selection: $priority) {
                Text("None").tag(0); Text("Medium").tag(1); Text("High").tag(2)
            }
            .pickerStyle(.segmented)
            .font(MacTokens.row)
            HStack {
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
                    .disabled(words.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(MacTokens.space6)
        .frame(width: 460)
        .onAppear {
            words = task.editableWords
            if let d = task.due { hasDue = true; due = d }
            if let t = task.dueTime, let parsed = Self.clock.date(from: t) { hasTime = true; time = parsed }
            priority = task.priority
        }
    }

    private func save() {
        let text = words, day = hasDue ? due : nil, stamp = hasDue && hasTime ? Self.clock.string(from: time) : nil, level = priority
        close()
        Task {
            _ = await store.updateTask(task, text: text, due: day, time: stamp, priority: level)
            await store.loadTasks()
        }
    }

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()
}

/// The tasks page's filters (task-filters-menu): priority and due date.
enum TaskFilter {
    static func keep(_ task: TaskItem, priority: String, due: String) -> Bool {
        switch priority {
        case "high": if task.priority < 2 { return false }
        case "medium": if task.priority < 1 { return false }
        default: break
        }
        switch due {
        case "dated": return task.due != nil
        case "undated": return task.due == nil
        default: return true
        }
    }
}

/// "Move to…" (task-move-picker.tsx, Todoist's `m`): pick a project, then,
/// when its note has headings, one of its sections. A project without
/// headings takes the task at once, at the end of its note. ⌘Z takes the
/// move back while nothing edited the notes since.
struct TaskMovePicker: View {
    let task: TaskItem
    let close: () -> Void
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @Environment(\.undoManager) private var undoManager
    @State private var project: TaskProject?
    @State private var sections: [String] = []

    var body: some View {
        ChoicePicker(prompt: project.map { "Section in \($0.title)…" } ?? "Move to project…",
                     empty: project == nil ? "No projects" : "No sections",
                     rows: rows, close: close, width: 280)
            .id(project?.path ?? "projects")
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Choose the project or section to move the selected tasks to")
    }

    private func rows(_ query: String) -> [PickerChoice] {
        let words = query.lowercased()
        guard let project else {
            return store.taskMoveProjects()
                .filter { words.isEmpty || $0.title.lowercased().contains(words) || $0.path.lowercased().contains(words) }
                .map { candidate in
                    PickerChoice(id: candidate.path, title: candidate.title, face: .icon("Folder"),
                                 trailing: candidate.path == task.notePath ? "Here" : nil, keepsOpen: true) { pick(candidate) }
                }
        }
        let none = PickerChoice(id: "(no section)", section: project.title, title: "No section", face: .icon("Folder")) { finish(project, nil) }
        let named = sections.filter { words.isEmpty || $0.lowercased().contains(words) }.map { name in
            PickerChoice(id: "§" + name, section: project.title, title: name, face: .icon("Hash")) { finish(project, name) }
        }
        return (words.isEmpty || "no section".contains(words) ? [none] : []) + named
    }

    private func pick(_ candidate: TaskProject) {
        Task {
            let names = await store.taskSections(of: candidate.path)
            if names.isEmpty { finish(candidate, nil) } else { sections = names; project = candidate }
        }
    }

    private func finish(_ target: TaskProject, _ section: String?) {
        close()
        let label = section.map { "\(target.title) / \($0)" } ?? target.title
        // The window's: the popover's own manager goes when it closes.
        let undo = NSApp.mainWindow?.undoManager ?? undoManager
        Task {
            guard let rewrites = await store.moveTask(task, to: TaskMove.Target(notePath: target.path, section: section)) else {
                session.notify("Couldn’t move the task. Try again.", failed: true)
                return
            }
            await store.loadTasks()
            session.notify("Moved to \(label)")
            undo?.registerUndo(withTarget: store) { store in
                Task { @MainActor in
                    let ok = await store.undoTaskMove(rewrites)
                    await store.loadTasks()
                    if !ok { MacSession.current?.notify("The note changed after the move, so it can’t be undone.", failed: true) }
                }
            }
            undo?.setActionName("Move Task")
        }
    }
}
