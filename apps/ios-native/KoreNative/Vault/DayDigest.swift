import Foundation

/// What a day holds, for the month a pinch zooms out to (core's
/// indexing/day-digests.ts, read here from the files): the daily note's
/// preview, its tasks, open tasks anywhere due that day, notes made that day.
struct DayDigest: Equatable, Sendable {
    let date: Date
    var preview = ""
    /// Checked tasks, and all tasks, in the day's own daily note.
    var tasksDone = 0
    var tasksTotal = 0
    /// Open tasks anywhere in the vault due that day.
    var tasksDue = 0
    /// Notes (not dailies) whose `created:` or `date:` is that day.
    var notesMade = 0
    /// The day has a daily note.
    var hasNote = false

    var isEmpty: Bool { !hasNote && tasksDue == 0 && notesMade == 0 }

    /// What the day holds beside its text, in the order the month shows it.
    /// Tasks due that day stand for its open ones.
    var marks: [DayMark] {
        let open = tasksTotal - tasksDone
        return [DayMark(kind: .done, count: tasksDone),
                tasksDue > 0 ? DayMark(kind: .due, count: tasksDue) : DayMark(kind: .open, count: open),
                DayMark(kind: .made, count: notesMade)].filter { $0.count > 0 }
    }
}

/// One of a day's counts in the month: its icon, and its words ("2 done").
struct DayMark: Equatable, Sendable {
    enum Kind: Sendable { case done, open, due, made }
    let kind: Kind
    let count: Int

    /// The calendar stands for a date alone: tasks due that day.
    var icon: String {
        switch kind {
        case .done: "CheckCircle"
        case .open: "Circle"
        case .due: "CalendarClock"
        case .made: "NotePlus"
        }
    }

    var words: String {
        switch kind {
        case .done: "\(count) done"
        case .open: "\(count) open"
        case .due: "\(count) due"
        case .made: "\(count) \(count == 1 ? "note" : "notes")"
        }
    }
}

extension Collection<DayDigest> {
    /// The days as one sentence: "13 days written, 14 tasks done, 9 notes made".
    var monthSentence: String {
        func part(_ count: Int, _ noun: String, _ verb: String) -> String { "\(count) \(noun)\(count == 1 ? "" : "s") \(verb)" }
        return [part(count(where: { !$0.preview.isEmpty }), "day", "written"),
                part(reduce(0) { $0 + $1.tasksDone }, "task", "done"),
                part(reduce(0) { $0 + $1.notesMade }, "note", "made")].joined(separator: ", ")
    }
}

enum MonthGrid {
    /// The weeks covering `month`, each seven days, starting on the
    /// calendar's first weekday.
    static func weeks(of month: Date, calendar: Calendar = DatePrefs.calendar) -> [[Date]] {
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let first = calendar.dateInterval(of: .weekOfYear, for: interval.start)?.start else { return [] }
        var weeks: [[Date]] = []
        var start = first
        while start < interval.end {
            weeks.append((0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) })
            guard let next = calendar.date(byAdding: .day, value: 7, to: start) else { break }
            start = next
        }
        return weeks
    }
}

extension Vault {
    /// The digests of `days`, keyed by the day's start.
    func dayDigests(_ days: [Date], layout: DailyLayout, openTasks: [TaskItem], notes: [NoteSummary], calendar: Calendar = .current) -> [Date: DayDigest] {
        let starts = days.map { calendar.startOfDay(for: $0) }
        let wanted = Set(starts)
        var out = Dictionary(uniqueKeysWithValues: starts.map { ($0, DayDigest(date: $0)) })
        for day in starts {
            let path = layout.path(for: day)
            guard let text = try? read(path) else { continue }
            out[day]?.hasNote = true
            let summary = NoteText.summarize(text, path: path)
            out[day]?.preview = summary.preview
            let tasks = TaskText.extract(text, path: path, title: summary.title, modified: .now, openOnly: false)
                .filter { !$0.checked || TaskMarks.isDone($0.raw) } // a cancelled one is neither open nor done
            out[day]?.tasksTotal = tasks.count
            out[day]?.tasksDone = tasks.filter(\.checked).count
        }
        for task in openTasks where !task.checked {
            guard let due = TaskDates.due(task.raw).map(calendar.startOfDay(for:)), wanted.contains(due) else { continue }
            out[due]?.tasksDue += 1
        }
        let others = notes.map(\.path).filter { TaskDates.daily($0, layout: layout) == nil }
        for values in frontmatter(of: others).values {
            guard let made = (values["created"] ?? values["date"]).map({ String($0.text.prefix(10)) }),
                  let day = TaskDates.iso.date(from: made).map(calendar.startOfDay(for:)), wanted.contains(day) else { continue }
            out[day]?.notesMade += 1
        }
        return out
    }
}
