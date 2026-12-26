import os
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
    private static let link = try! NSRegularExpression(pattern: #"\[\[(\d{4}-\d{2}-\d{2})\]\]"#)
    private static let timePrefix = try! NSRegularExpression(pattern: #"^[ \t]*@(\d{1,2}):(\d{2})(?!\d)"#)
    private static let day = try! NSRegularExpression(pattern: #"(\d{4}-\d{2}-\d{2})"#)
    /// What may follow a due stamp on its line: a time, tags, links, a block id.
    private static let tail = try! NSRegularExpression(pattern: #"^(?:[ \t]*@\d{1,2}:\d{2})?(?:[ \t]+(?:@repeat\([^)\n]*\)|#[^\s#]+|\[\[[^\]\n]+\]\]|\^[A-Za-z0-9-]+))*[ \t\r]*$"#)
    /// What may precede a due stamp written first: the line start or the
    /// task's marker, then an optional `!` or `!!`.
    private static let lead = try! NSRegularExpression(pattern: #"(?:^|\#(TaskMarks.box))[ \t]*(?:!{1,2}[ \t]+)?$"#)

    static let iso: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// A task's due stamp: `[[2026-11-09]]`, then an optional `@15:00`.
    struct DueStamp: Equatable {
        let date: String
        /// Normalized `HH:MM`; nil when absent or impossible.
        let time: String?
        /// The date link alone, and the link with its time, in the text.
        let link: NSRange
        let full: NSRange
    }

    /// `@HH:MM` at the start of `text` (task-due.ts `matchDueTimePrefix`):
    /// the hour padded to two digits; an impossible hour or minute is none.
    static func timePrefixMatch(_ text: String) -> (time: String, length: Int)? {
        let ns = text as NSString
        guard let m = timePrefix.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              let hour = Int(ns.substring(with: m.range(at: 1))), let minute = Int(ns.substring(with: m.range(at: 2))),
              hour <= 23, minute <= 59 else { return nil }
        return (String(format: "%02d:%02d", hour, minute), m.range.length)
    }

    /// The first valid `[[YYYY-MM-DD]]` in due-stamp position on the text's
    /// line (task-due.ts `dueDateLinkInContent`): it carries a time, ends the
    /// line (give or take stamps), or opens it. A date mentioned mid-sentence
    /// is not a due date.
    static func dueStamp(_ text: String) -> DueStamp? {
        let ns = text as NSString
        for match in link.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let dateText = ns.substring(with: match.range(at: 1))
            // A day that is not on the calendar (`2026-02-31`) is no due date.
            guard let parsed = iso.date(from: dateText), iso.string(from: parsed) == dateText else { continue }
            let breakBefore = ns.range(of: "\n", options: .backwards, range: NSRange(location: 0, length: match.range.location))
            let lineStart = breakBefore.location == NSNotFound ? 0 : breakBefore.upperBound
            let newline = ns.range(of: "\n", range: NSRange(location: match.range.upperBound, length: ns.length - match.range.upperBound))
            let lineEnd = newline.location == NSNotFound ? ns.length : newline.location
            let after = ns.substring(with: NSRange(location: match.range.upperBound, length: lineEnd - match.range.upperBound))
            let before = ns.substring(with: NSRange(location: lineStart, length: match.range.location - lineStart))
            let time = timePrefixMatch(after)
            let isDue = time != nil
                || tail.firstMatch(in: after, range: NSRange(location: 0, length: (after as NSString).length)) != nil
                || lead.firstMatch(in: before, range: NSRange(location: 0, length: (before as NSString).length)) != nil
            guard isDue else { continue }
            return DueStamp(
                date: dateText,
                time: time?.time,
                link: match.range,
                full: NSRange(location: match.range.location, length: match.range.length + (time?.length ?? 0))
            )
        }
        return nil
    }

    /// The due date in a task's text (after its `[ ]`). Every view asks it of
    /// every task each time the tasks change: each text with a link is read
    /// once, one without has no due date and nothing to keep.
    static func due(_ raw: String) -> Date? {
        guard raw.contains("[[") else { return nil }
        if let known = dueCache.withLock({ $0[raw] }) { return known }
        let date = dueStamp(raw).flatMap { iso.date(from: $0.date) }
        dueCache.withLock { cache in
            if cache.count > 20_000 { cache.removeAll() }
            cache[raw] = date
        }
        return date
    }

    private static let dueCache = OSAllocatedUnfairLock(initialState: [String: Date?]())

    /// The date a daily note stands for, from its file name.
    static func daily(_ path: String, layout: DailyLayout) -> Date? {
        guard layout.folder.isEmpty || path.hasPrefix(layout.folder + "/") else { return nil }
        // Parsing a date is the costly part of grouping the Tasks screen,
        // which redraws often: each path is read once per layout.
        let key = layout.folder + "\u{1}" + layout.format + "\u{1}" + path
        if let known = dailyCache.withLock({ $0[key] }) { return known }
        let date = parseDaily(path, layout: layout)
        dailyCache.withLock { cache in
            if cache.count > 20_000 { cache.removeAll() }
            cache[key] = date
        }
        return date
    }

    private static let dailyCache = OSAllocatedUnfairLock(initialState: [String: Date?]())

    private static func parseDaily(_ path: String, layout: DailyLayout) -> Date? {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        guard let m = day.firstMatch(in: name, range: NSRange(location: 0, length: (name as NSString).length)),
              let date = iso.date(from: (name as NSString).substring(with: m.range(at: 1))),
              layout.path(for: date) == path else { return nil }
        return date
    }

    /// `[[date]]` and `@HH:MM` set (or removed, with nil) at the end of the
    /// task line, replacing the due stamp already there.
    static func settingDue(_ date: Date?, time: String? = nil, in line: String) -> String {
        var out = line
        if let stamp = dueStamp(line) {
            let ns = line as NSString
            var from = stamp.full.location
            while from > 0, [" ", "\t"].contains(ns.substring(with: NSRange(location: from - 1, length: 1))) { from -= 1 }
            out = ns.replacingCharacters(in: NSRange(location: from, length: stamp.full.upperBound - from), with: "")
        }
        out = out.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression)
        if let date {
            out += " [[\(iso.string(from: date))]]"
            if let time { out += " @\(time)" }
        }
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
    /// A note group of a pinned note.
    var pinned = false
}

/// Which groups the All view shows (the task filters drawer): the five
/// buckets, on by default, and the completed history, off by default.
/// Stored as a run of six 0/1 digits so one `@AppStorage` keeps it.
struct TaskFilters: Equatable, RawRepresentable {
    var pinned = true, current = true, overdue = true, upcoming = true, other = true
    var archived = false

    init() {}

    init?(rawValue: String) {
        let bits = Array(rawValue)
        guard bits.count == 6, bits.allSatisfy({ $0 == "0" || $0 == "1" }) else { return nil }
        (pinned, current, overdue, upcoming, other, archived) = (bits[0] == "1", bits[1] == "1", bits[2] == "1", bits[3] == "1", bits[4] == "1", bits[5] == "1")
    }

    var rawValue: String { [pinned, current, overdue, upcoming, other, archived].map { $0 ? "1" : "0" }.joined() }
}

extension TaskView {
    /// `pinned`: the paths of pinned notes, for the All view's note groups.
    func groups(_ tasks: [TaskItem], layout: DailyLayout, now: Date = .now, filters: TaskFilters = TaskFilters(), pinned: Set<String> = [], projects: TaskProjects = .none) -> [TaskGroup] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        // Many tasks share a few days: the calendar is asked once for each.
        var starts: [Date: Date] = [:]
        func startOfDay(_ date: Date) -> Date {
            if let known = starts[date] { return known }
            let start = calendar.startOfDay(for: date)
            starts[date] = start
            return start
        }
        func dates(_ t: TaskItem) -> (due: Date?, daily: Date?) {
            (TaskDates.due(t.raw).map(startOfDay), TaskDates.daily(t.notePath, layout: layout))
        }
        switch self {
        case .done:
            return Self.byNote(tasks)
        case .all:
            // Current, Overdue, Upcoming, then one group per note (group-tasks.ts):
            // only a due date in the past is overdue, a task in a past daily is current.
            var current: [(Date, TaskItem)] = [], overdue: [(Date, TaskItem)] = [], upcoming: [(Date, TaskItem)] = []
            var undated: [TaskItem] = []
            for task in tasks {
                let d = dates(task)
                guard let date = d.due ?? d.daily else { undated.append(task); continue }
                if let due = d.due, due < today { overdue.append((date, task)) } else if date > today { upcoming.append((date, task)) } else { current.append((date, task)) }
            }
            func ordered(_ items: [(Date, TaskItem)]) -> [TaskItem] {
                items.sorted { a, b in
                    if a.0 != b.0 { return a.0 < b.0 }
                    if a.1.priority != b.1.priority { return a.1.priority > b.1.priority }
                    if a.1.notePath != b.1.notePath { return a.1.notePath < b.1.notePath }
                    return a.1.offset < b.1.offset
                }.map(\.1)
            }
            var groups: [TaskGroup] = []
            for (id, title, items, on) in [("current", "Current", current, filters.current), ("overdue", "Overdue", overdue, filters.overdue), ("upcoming", "Upcoming", upcoming, filters.upcoming)] where on && !items.isEmpty {
                groups.append(TaskGroup(id: id, title: title, notePath: nil, tasks: ordered(items)))
            }
            let notes = Self.byNote(undated).map { group -> TaskGroup in
                var group = group
                group.pinned = pinned.contains(group.id)
                group.tasks = Self.byPriority(group.tasks)
                return group
            }
            let shown = notes.filter { $0.pinned ? filters.pinned : filters.other }
            return groups + shown.filter(\.pinned) + shown.filter { !$0.pinned }
        case .projects:
            return Self.byProject(tasks, projects: projects, layout: layout, pinned: pinned)
        case .inbox:
            // One "Inbox" group, newest capture first (task-views.ts `groupInbox`).
            let inbox = tasks.compactMap { task -> (Date, TaskItem)? in
                let d = dates(task)
                guard d.due == nil, let daily = d.daily, daily < today else { return nil }
                return (daily, task)
            }
            let sorted = inbox.enumerated().sorted { a, b in
                if a.element.0 != b.element.0 { return a.element.0 > b.element.0 }
                if a.element.1.priority != b.element.1.priority { return a.element.1.priority > b.element.1.priority }
                return a.offset < b.offset
            }.map(\.element.1)
            return sorted.isEmpty ? [] : [TaskGroup(id: "inbox", title: "Inbox", notePath: nil, tasks: sorted)]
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
        let levels = tasks.map(\.priority)
        return tasks.indices.sorted { (levels[$1], $0) < (levels[$0], $1) }.map { tasks[$0] }
    }

    static func dayTitle(_ day: Date) -> String {
        if Calendar.current.isDateInTomorrow(day) { return "Tomorrow" }
        return DatePrefs.mobileDayTitle(day)
    }

    /// One group per project (task-views.ts `groupProjects`): a project's own
    /// notes first, in file order, then tasks linked in from daily notes,
    /// newest day first. Pinned projects, then the most recently edited.
    static func byProject(_ tasks: [TaskItem], projects: TaskProjects, layout: DailyLayout, pinned: Set<String>) -> [TaskGroup] {
        var order: [TaskProject] = []
        var grouped: [String: [TaskItem]] = [:]
        for task in tasks {
            guard let project = projects.project(for: task, inDaily: TaskDates.daily(task.notePath, layout: layout) != nil) else { continue }
            if grouped[project.path] == nil { order.append(project) }
            grouped[project.path, default: []].append(task)
        }
        func inOrder(_ a: TaskItem, _ b: TaskItem) -> Bool {
            if a.notePath == b.notePath {
                return a.priority != b.priority ? a.priority > b.priority : a.offset < b.offset
            }
            let aDay = TaskDates.daily(a.notePath, layout: layout), bDay = TaskDates.daily(b.notePath, layout: layout)
            if (aDay != nil) != (bDay != nil) { return aDay == nil }
            if let aDay, let bDay, aDay != bDay { return aDay > bDay }
            return a.notePath < b.notePath
        }
        return order.map { project in
            var group = TaskGroup(id: "project:" + project.path, title: project.title, notePath: project.path, tasks: (grouped[project.path] ?? []).sorted(by: inOrder))
            group.pinned = pinned.contains(project.path)
            return group
        }
        .sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }
            let aTime = a.tasks[0].noteModified, bTime = b.tasks[0].noteModified
            return aTime != bTime ? aTime > bTime : (a.notePath ?? "") < (b.notePath ?? "")
        }
    }

    /// How many of the open tasks each view holds, for the chips.
    static func counts(_ open: [TaskItem], layout: DailyLayout, now: Date = .now, projects: TaskProjects) -> [TaskView: Int] {
        Dictionary(uniqueKeysWithValues: allCases.filter { $0 != .done }.map { view in
            (view, view == .all ? open.count : view.groups(open, layout: layout, now: now, projects: projects).reduce(0) { $0 + $1.tasks.count })
        })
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
    /// Where a task sits in `source` now: by offset while that line still
    /// holds it, else the one task with the same line; anything else is stale.
    func offset(of task: TaskItem, in source: String) throws -> Int {
        let found = TaskText.extract(source, path: task.notePath, title: "", modified: .distantPast, openOnly: false)
        if found.contains(where: { $0.offset == task.offset && $0.raw == task.raw }) { return task.offset }
        let matches = found.filter { $0.raw == task.raw }
        guard matches.count == 1 else { throw TaskError.stale }
        return matches[0].offset
    }

    /// One task line from its parts: words, `!` priority, due date and time.
    static func taskLine(marker: String, words: String, due: Date?, time: String?, priority: Int) -> String {
        var text = words.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        if priority > 0 { text = String(repeating: "!", count: min(priority, 2)) + " " + text }
        return TaskDates.settingDue(due, time: due == nil ? nil : time, in: marker + " " + text)
    }

    /// Rewrites one task line with new words, due date and time, and
    /// priority, found the way a tick finds it. An embed the words still hold
    /// keeps its stored snapshot.
    func updateTask(_ task: TaskItem, text: String, due: Date?, time: String?, priority: Int) throws -> String {
        let source = try read(task.notePath)
        let offset = try offset(of: task, in: source)
        let ns = source as NSString
        let line = ns.lineRange(for: NSRange(location: offset, length: 0))
        let lead = ns.substring(with: NSRange(location: line.location, length: offset - line.location))
        let box = ns.substring(with: NSRange(location: offset, length: 3))
        let typed = Self.taskLine(marker: lead + box, words: text, due: due, time: time, priority: priority)
        let rebuilt = InlineEmbeds.restoringSnapshots(in: typed, from: task.raw)
        let original = ns.substring(with: line)
        let ending = original.hasSuffix("\r\n") ? "\r\n" : original.hasSuffix("\n") ? "\n" : ""
        let next = ns.replacingCharacters(in: line, with: rebuilt + ending)
        _ = try save(next, to: task.notePath, base: source)
        return next
    }

    /// The task's line made a plain bullet: the marker goes, the words stay
    /// (task-edit.ts `taskLineToBullet`).
    func convertTaskToBullet(_ task: TaskItem) throws -> String {
        let source = try read(task.notePath)
        let offset = try offset(of: task, in: source)
        let ns = source as NSString
        var end = offset + 3
        while end < ns.length, [" ", "\t"].contains(ns.substring(with: NSRange(location: end, length: 1))) { end += 1 }
        let next = ns.replacingCharacters(in: NSRange(location: offset, length: end - offset), with: "")
        _ = try save(next, to: task.notePath, base: source)
        return next
    }

    /// The task's whole line removed, its newline with it (task-edit.ts
    /// `removeTaskLine`); lines under it stay.
    func removeTask(_ task: TaskItem) throws -> String {
        let source = try read(task.notePath)
        let offset = try offset(of: task, in: source)
        let ns = source as NSString
        let next = ns.replacingCharacters(in: ns.lineRange(for: NSRange(location: offset, length: 0)), with: "")
        _ = try save(next, to: task.notePath, base: source)
        return next
    }

    /// Adds a new open task as the last line of `path`, creating the note
    /// (a day's daily) when there is none.
    func addTask(words: String, due: Date?, time: String?, priority: Int, to path: String) throws {
        // With no day picked, one linked in the words stays the due date.
        let linked = due == nil ? TaskDates.dueStamp(words) : nil
        let day = due ?? linked.flatMap { TaskDates.iso.date(from: $0.date) }
        try append(Self.taskLine(marker: "- [ ]", words: words, due: day, time: time ?? linked?.time, priority: priority), to: path)
    }
}

extension TaskItem {
    /// The words to edit: Markdown kept; marker, priority, due stamp and an
    /// embed's stored snapshot left out (`updateTask` puts the snapshot back).
    var editableWords: String {
        TaskDates.settingDue(nil, in: InlineEmbeds.hidingSnapshots(in: String(raw.dropFirst(3)))).trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"^!{1,2}(?:[ \t]+|$)"#, with: "", options: .regularExpression)
    }

    /// Kore's priority, written in the task as a leading bang run
    /// (task-priority.ts): `!!` high (2), `!` medium (1), none (0).
    var priority: Int {
        // Every sort asks this of every task it compares: read by hand, no regex.
        let space = UInt8(ascii: " "), tab = UInt8(ascii: "\t")
        let content = raw.dropFirst(3).utf8.drop { $0 == space || $0 == tab }
        let bangs = content.prefix { $0 == UInt8(ascii: "!") }.count, rest = content.dropFirst(bangs)
        guard bangs == 1 || bangs == 2 else { return 0 }
        // A line that ends in `\r\n` keeps its `\r`.
        return rest.isEmpty || rest.first == space || rest.first == tab || rest.elementsEqual([UInt8(ascii: "\r")]) ? bangs : 0
    }

    var due: Date? { TaskDates.due(raw) }

    /// What the task says, as plain text: without its priority, due stamp,
    /// repeat token, or Markdown.
    var words: String { TaskText.plain(TaskRepeats.removing(from: editableWords)) }

    /// The due time, `HH:MM`, written after the due date as `@15:00`.
    var dueTime: String? { TaskDates.dueStamp(raw)?.time }
}
