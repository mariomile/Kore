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
        var task = QuickTask(words: "")
        var text = " " + typed + " "
        // The words inside a link are a note's name, never a day or a time.
        let links = text.matches(of: #/\[\[[^\]\n]+\]\]/#).map { String($0.output) }
        for link in links { text = text.replacingOccurrences(of: link, with: Self.held(links.firstIndex(of: link) ?? 0)) }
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
        for (index, link) in links.enumerated() { text = text.replacingOccurrences(of: Self.held(index), with: link) }
        task.words = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        // A day linked where a due date goes is the due date, over one in words.
        if let stamp = TaskDates.dueStamp(task.words), let day = TaskDates.iso.date(from: stamp.date) {
            task.due = day
            task.words = TaskDates.settingDue(nil, in: task.words).trimmingCharacters(in: .whitespaces)
        }
        // A time alone is today's.
        if task.due == nil, task.time != nil { task.due = today }
        return task
    }

    /// Stands for the `index`th link while the words around it are read.
    private static func held(_ index: Int) -> String { "\u{FFFC}\(index)\u{FFFC}" }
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
            .help(Self.name(priority))
    }

    static func name(_ priority: Int) -> String { priority >= 2 ? "High priority" : "Medium priority" }
}

/// A task's menu (task-row context menu): due date, priority, edit, delete.
/// On one of several selected it acts on all of them.
struct TaskMenu: View {
    let task: TaskItem
    let edit: () -> Void
    let desk: TaskDesk
    @Environment(MacSession.self) private var session

    var body: some View {
        let tasks = desk.scope(of: task)
        if tasks.count == 1 {
            Button("Details and hand over") { desk.open(task.id) }
            Button("Edit…", action: edit)
        }
        Menu("Due") {
            Button("Today") { desk.schedule(tasks, on: Self.day(0)) }
            Button("Tomorrow") { desk.schedule(tasks, on: Self.day(1)) }
            Button("Next week") { desk.schedule(tasks, on: Self.day(7)) }
            if tasks.contains(where: { $0.due != nil }) {
                Divider()
                Button("No date") { desk.schedule(tasks, on: nil) }
            }
        }
        Menu("Priority") {
            ForEach([(2, "High"), (1, "Medium"), (0, "None")], id: \.0) { level, name in
                Toggle(name, isOn: Binding(get: { tasks.allSatisfy { $0.priority == level } }, set: { _ in desk.run(.priority { _ in level }, on: tasks) }))
            }
        }
        Button("Move to…") { desk.open(.move, on: task) }
        Divider()
        if tasks.count == 1 { Button("Open note") { session.go(.note(task.notePath)) } }
        Button("Convert to bullet") { desk.run(.bullet, on: tasks) }
        Divider()
        Button(tasks.count == 1 ? "Delete task" : "Delete \(tasks.count) tasks", role: .destructive) { desk.run(.delete, on: tasks) }
    }

    private static func day(_ ahead: Int) -> Date? {
        Calendar.current.date(byAdding: .day, value: ahead, to: Calendar.current.startOfDay(for: Date()))
    }
}

extension TaskItem {
    /// The day linked in `words` where a due date goes, when it was not there
    /// before: typed or picked, it is the task's new due date.
    func linkedDay(in words: String) -> Date? {
        guard let stamp = TaskDates.dueStamp(words), stamp.date != TaskDates.dueStamp(editableWords)?.date else { return nil }
        return TaskDates.iso.date(from: stamp.date)
    }

    /// The time written after that day.
    func linkedTime(in words: String) -> String? {
        linkedDay(in: words) == nil ? nil : TaskDates.dueStamp(words)?.time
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
    @State private var first = FirstPress()

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            Text("Edit task").font(MacTokens.headline).foregroundStyle(MacTokens.text)
            DialogField(text: $words, name: "Task", placeholder: "Task", opens: true, submit: save)
            HStack(spacing: MacTokens.space3) {
                Toggle("Due", isOn: $hasDue).toggleStyle(.kore).controlSize(.small)
                if hasDue {
                    DatePicker("", selection: $due, displayedComponents: .date).labelsHidden()
                    Toggle("Time", isOn: $hasTime).toggleStyle(.kore).controlSize(.small)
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
                    .disabled(isEmpty)
            }
        }
        .dialogCard(width: 460)
        .onAppear {
            words = task.editableWords
            if let d = task.due { hasDue = true; due = d }
            if let t = task.dueTime, let parsed = Self.clock.date(from: t) { hasTime = true; time = parsed }
            priority = task.priority
        }
    }

    private var isEmpty: Bool { words.trimmingCharacters(in: .whitespaces).isEmpty }

    private func save() {
        guard !isEmpty, first() else { return }
        let text = words, level = priority
        let day = task.linkedDay(in: text) ?? (hasDue ? due : nil)
        let stamp = task.linkedTime(in: text) ?? (hasDue && hasTime ? Self.clock.string(from: time) : nil)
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
/// headings takes the tasks at once, at the end of its note.
struct TaskMovePicker: View {
    let tasks: [TaskItem]
    let close: () -> Void
    let move: (TaskMove.Target, _ label: String) -> Void
    @Environment(VaultStore.self) private var store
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
                                 trailing: tasks.allSatisfy { $0.notePath == candidate.path } ? "Here" : nil, keepsOpen: true) { pick(candidate) }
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
        move(TaskMove.Target(notePath: target.path, section: section), section.map { "\(target.title) / \($0)" } ?? target.title)
    }
}
