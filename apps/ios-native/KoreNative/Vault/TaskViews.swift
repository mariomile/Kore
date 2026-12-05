import Foundation

/// Kore's Tasks views (packages/core/src/indexing/task-views.ts), on the
/// iPhone: a task's day is its due stamp (`[[2026-12-05]]`, optionally
/// `@15:00`, at the end or the start of its line), else the date of the
/// daily note it sits in.
///
/// - Inbox: undated tasks left in past daily notes.
/// - Today: overdue, due today, or jotted in today's daily note.
/// - Upcoming: one group per day for the next week, then Later.
/// - Projects: tasks in regular notes, one group per note.
/// - All: every open task by note.
/// - Done: ticked tasks, newest note first (Kore's "Show archived").
enum TaskView: String, CaseIterable, Identifiable {
    case inbox, today, upcoming, projects, all, done
    var id: String { rawValue }

    var title: String {
        switch self {
        case .inbox: "Inbox"
        case .today: "Today"
        case .upcoming: "Upcoming"
        case .projects: "Projects"
        case .all: "All"
        case .done: "Done"
        }
    }

    var icon: String {
        switch self {
        case .inbox: "Inbox"
        case .today: "Star"
        case .upcoming: "CalendarDays"
        case .projects: "Folder"
        case .all: "Checklist"
        case .done: "CheckCircle"
        }
    }
}

enum TaskDates {
    private static let stamp = try! NSRegularExpression(pattern: #"\[\[(\d{4}-\d{2}-\d{2})\]\](?:[ \t]*@\d{1,2}:\d{2})?"#)
    private static let day = try! NSRegularExpression(pattern: #"(\d{4}-\d{2}-\d{2})"#)
    /// What may follow a due stamp on its line: a time, tags, links, a block id.
    private static let tail = try! NSRegularExpression(pattern: #"^(?:[ \t]*@\d{1,2}:\d{2})?(?:[ \t]+(?:@repeat\([^)\n]*\)|#[^\s#]+|\[\[[^\]\n]+\]\]|\^[A-Za-z0-9-]+))*[ \t\r]*$"#)

    static let iso: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// The due date in a task's text (after its `[ ]`), when the date link is
    /// in stamp position: last on the line (give or take stamps) or first.
    static func due(_ raw: String) -> Date? {
        let ns = raw as NSString
        for match in stamp.matches(in: raw, range: NSRange(location: 0, length: ns.length)).reversed() {
            let after = ns.substring(from: NSMaxRange(match.range))
            let before = ns.substring(to: match.range.location)
            let atEnd = tail.firstMatch(in: after, range: NSRange(location: 0, length: (after as NSString).length)) != nil
            let atStart = before.replacingOccurrences(of: #"^\[[ xX]\][ \t]*(!{1,2}[ \t]+)?"#, with: "", options: .regularExpression).isEmpty
            if atEnd || atStart { return iso.date(from: ns.substring(with: match.range(at: 1))) }
        }
        return nil
    }

    /// The date a daily note stands for, from its file name.
    static func daily(_ path: String, layout: DailyLayout) -> Date? {
        guard layout.folder.isEmpty || path.hasPrefix(layout.folder + "/") else { return nil }
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        guard let m = day.firstMatch(in: name, range: NSRange(location: 0, length: (name as NSString).length)),
              let date = iso.date(from: (name as NSString).substring(with: m.range(at: 1))),
              layout.path(for: date) == path else { return nil }
        return date
    }

    /// `[[date]]` set (or removed, with nil) at the end of the task line at
    /// `task.offset`, replacing a due stamp already there.
    static func settingDue(_ date: Date?, in line: String) -> String {
        let ns = line as NSString
        var out = line
        for match in stamp.matches(in: line, range: NSRange(location: 0, length: ns.length)).reversed() {
            let after = ns.substring(from: NSMaxRange(match.range))
            if tail.firstMatch(in: after, range: NSRange(location: 0, length: (after as NSString).length)) != nil {
                out = (out as NSString).replacingCharacters(in: match.range, with: "")
                break
            }
        }
        out = out.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression)
        if let date { out += " [[\(iso.string(from: date))]]" }
        return out
    }
}

/// One group of rows on the Tasks screen.
struct TaskGroup: Identifiable {
    let id: String
    let title: String
    /// The note the header opens; nil for a day or Overdue.
    let notePath: String?
    var tasks: [TaskItem]
}

extension TaskView {
    func groups(_ tasks: [TaskItem], layout: DailyLayout, now: Date = .now) -> [TaskGroup] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        func dates(_ t: TaskItem) -> (due: Date?, daily: Date?) {
            (TaskDates.due(t.raw).map { calendar.startOfDay(for: $0) }, TaskDates.daily(t.notePath, layout: layout))
        }
        switch self {
        case .all, .done:
            return Self.byNote(tasks)
        case .projects:
            return Self.byNote(tasks.filter { dates($0).daily == nil })
        case .inbox:
            return Self.byNote(tasks.filter { let d = dates($0); return d.due == nil && (d.daily.map { $0 < today } ?? false) })
        case .today:
            var overdue: [TaskItem] = [], due: [TaskItem] = []
            for task in tasks {
                let d = dates(task)
                if let date = d.due {
                    if date < today { overdue.append(task) } else if date == today { due.append(task) }
                } else if d.daily == today {
                    due.append(task)
                }
            }
            var groups: [TaskGroup] = []
            if !overdue.isEmpty { groups.append(TaskGroup(id: "overdue", title: "Overdue", notePath: nil, tasks: Self.byPriority(overdue))) }
            if !due.isEmpty { groups.append(TaskGroup(id: "today", title: "Today", notePath: nil, tasks: Self.byPriority(due))) }
            return groups
        case .upcoming:
            var byDay: [Date: [TaskItem]] = [:], later: [TaskItem] = []
            let horizon = calendar.date(byAdding: .day, value: 7, to: today) ?? today
            for task in tasks {
                let d = dates(task)
                guard let date = d.due ?? d.daily, date > today else { continue }
                if date <= horizon { byDay[date, default: []].append(task) } else { later.append(task) }
            }
            var groups = byDay.keys.sorted().map { day in
                TaskGroup(id: TaskDates.iso.string(from: day), title: Self.dayTitle(day), notePath: nil, tasks: Self.byPriority(byDay[day] ?? []))
            }
            if !later.isEmpty { groups.append(TaskGroup(id: "later", title: "Later", notePath: nil, tasks: Self.byPriority(later))) }
            return groups
        }
    }

    /// High priority first, then medium, then the rest, each in place
    /// (task-views.ts `byPriorityThenPosition`).
    static func byPriority(_ tasks: [TaskItem]) -> [TaskItem] {
        tasks.enumerated().sorted { ($1.element.priority, $0.offset) < ($0.element.priority, $1.offset) }.map(\.element)
    }

    static func dayTitle(_ day: Date) -> String {
        if Calendar.current.isDateInTomorrow(day) { return "Tomorrow" }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    /// One group per note, newest note first, tasks in file order.
    static func byNote(_ tasks: [TaskItem]) -> [TaskGroup] {
        var order: [String] = []
        var byPath: [String: [TaskItem]] = [:]
        for task in tasks {
            if byPath[task.notePath] == nil { order.append(task.notePath) }
            byPath[task.notePath, default: []].append(task)
        }
        return order.map { path in
            let items = (byPath[path] ?? []).sorted { $0.offset < $1.offset }
            return TaskGroup(id: path, title: items.first?.noteTitle ?? path, notePath: path, tasks: items)
        }
    }
}

extension Vault {
    /// Rewrites one task line with new words and due date, found the way a
    /// tick finds it: by offset while that line still holds the task, else
    /// the one task with the same words; anything else is stale.
    func updateTask(_ task: TaskItem, text: String, due: Date?, priority: Int) throws -> String {
        let source = try read(task.notePath)
        let found = TaskText.extract(source, path: task.notePath, title: "", modified: .distantPast, openOnly: false)
        let offset: Int
        if found.contains(where: { $0.offset == task.offset && $0.raw == task.raw }) {
            offset = task.offset
        } else {
            let matches = found.filter { $0.raw == task.raw }
            guard matches.count == 1 else { throw TaskError.stale }
            offset = matches[0].offset
        }
        let ns = source as NSString
        let line = ns.lineRange(for: NSRange(location: offset, length: 0))
        let lead = ns.substring(with: NSRange(location: line.location, length: offset - line.location))
        let box = ns.substring(with: NSRange(location: offset, length: 3))
        var words = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        if priority > 0 { words = String(repeating: "!", count: min(priority, 2)) + " " + words }
        let rebuilt = TaskDates.settingDue(due, in: lead + box + " " + words)
        let original = ns.substring(with: line)
        let ending = original.hasSuffix("\r\n") ? "\r\n" : original.hasSuffix("\n") ? "\n" : ""
        let next = ns.replacingCharacters(in: line, with: rebuilt + ending)
        _ = try save(next, to: task.notePath, base: source)
        return next
    }
}

extension TaskItem {
    /// The words to edit: Markdown kept; marker, priority and due stamp left out.
    var editableWords: String {
        TaskDates.settingDue(nil, in: String(raw.dropFirst(3))).trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"^!{1,2}(?:[ \t]+|$)"#, with: "", options: .regularExpression)
    }

    /// Kore's priority, written in the task as a leading bang run
    /// (task-priority.ts): `!!` high (2), `!` medium (1), none (0).
    var priority: Int {
        let content = String(raw.dropFirst(3).drop { $0 == " " || $0 == "\t" })
        guard let bangs = content.range(of: #"^!{1,2}(?=[ \t]|$)"#, options: .regularExpression) else { return 0 }
        return content.distance(from: bangs.lowerBound, to: bangs.upperBound)
    }

    var due: Date? { TaskDates.due(raw) }
}
