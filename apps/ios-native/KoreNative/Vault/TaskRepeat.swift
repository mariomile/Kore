import Foundation

/// Recurring tasks (packages/core indexing/task-repeat.ts). A task opts in
/// with `@repeat(weekly)` in its own text; ticking it appends the next
/// occurrence: the same words with the `[[YYYY-MM-DD]]` due date advanced by
/// the interval (added when the task had none).
struct TaskRepeat: Equatable {
    enum Unit { case day, week, month, year }
    var every: Int
    var unit: Unit
}

enum TaskRepeats {
    private static let token = try! NSRegularExpression(pattern: #"@repeat\(\s*([^()\s]+)\s*\)"#, options: .caseInsensitive)
    private static let counted = try! NSRegularExpression(pattern: #"^(\d{1,3})([dwmy])$"#)

    /// The repeat rule in a task's text, or nil: `daily`, `weekly`,
    /// `monthly`, `yearly`, or a count with a unit letter (`2w`, `10d`).
    static func parse(_ content: String) -> TaskRepeat? {
        let ns = content as NSString
        guard let m = token.firstMatch(in: content, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let spec = ns.substring(with: m.range(at: 1)).lowercased()
        switch spec {
        case "daily": return TaskRepeat(every: 1, unit: .day)
        case "weekly": return TaskRepeat(every: 1, unit: .week)
        case "monthly": return TaskRepeat(every: 1, unit: .month)
        case "yearly": return TaskRepeat(every: 1, unit: .year)
        default: break
        }
        let s = spec as NSString
        guard let c = counted.firstMatch(in: spec, range: NSRange(location: 0, length: s.length)),
              let every = Int(s.substring(with: c.range(at: 1))), every >= 1 else { return nil }
        let unit: TaskRepeat.Unit = switch s.substring(with: c.range(at: 2)) {
        case "d": .day
        case "w": .week
        case "m": .month
        default: .year
        }
        return TaskRepeat(every: every, unit: unit)
    }

    /// The `@repeat(…)` token for a rule; nil for a count `parse` would not
    /// read back.
    static func format(_ rule: TaskRepeat) -> String? {
        guard (1...999).contains(rule.every) else { return nil }
        let words: [TaskRepeat.Unit: String] = [.day: "daily", .week: "weekly", .month: "monthly", .year: "yearly"]
        let letters: [TaskRepeat.Unit: String] = [.day: "d", .week: "w", .month: "m", .year: "y"]
        return "@repeat(\(rule.every == 1 ? words[rule.unit]! : "\(rule.every)\(letters[rule.unit]!)"))"
    }

    /// How a rule reads on a row and in the sheet.
    static func label(_ rule: TaskRepeat) -> String {
        let names: [TaskRepeat.Unit: (one: String, many: String)] = [
            .day: ("Daily", "days"), .week: ("Weekly", "weeks"), .month: ("Monthly", "months"), .year: ("Yearly", "years"),
        ]
        let name = names[rule.unit]!
        return rule.every == 1 ? name.one : "Every \(rule.every) \(name.many)"
    }

    /// The text without its repeat token, when the token is a valid rule.
    static func removing(from content: String) -> String {
        guard parse(content) != nil else { return content }
        return content.replacingOccurrences(of: #"[ \t]*@repeat\(\s*[^()\s]+\s*\)"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespaces)
    }

    // MARK: Dates

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private static func parts(_ iso: String) -> (year: Int, month: Int, day: Int) {
        let p = iso.split(separator: "-").compactMap { Int($0) }
        return (p[0], p[1], p[2])
    }

    private static func iso(_ year: Int, _ month: Int, _ day: Int) -> String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    private static func addDays(_ date: String, _ days: Int) -> String {
        let p = parts(date)
        let base = utc.date(from: DateComponents(year: p.year, month: p.month, day: p.day))!
        let next = utc.dateComponents([.year, .month, .day], from: utc.date(byAdding: .day, value: days, to: base)!)
        return iso(next.year!, next.month!, next.day!)
    }

    /// Month arithmetic that clamps the day (Jan 31 + 1 month is Feb 28 or 29).
    private static func addMonths(_ date: String, _ months: Int) -> String {
        let p = parts(date)
        let index = p.year * 12 + (p.month - 1) + months
        let year = index / 12, month = index % 12 + 1
        let first = utc.date(from: DateComponents(year: year, month: month, day: 1))!
        let length = utc.range(of: .day, in: .month, for: first)!.count
        return iso(year, month, min(p.day, length))
    }

    private static func advance(_ date: String, _ rule: TaskRepeat) -> String {
        switch rule.unit {
        case .day: addDays(date, rule.every)
        case .week: addDays(date, rule.every * 7)
        case .month: addMonths(date, rule.every)
        case .year: addMonths(date, rule.every * 12)
        }
    }

    /// The day the next occurrence lands on: the base advanced by the
    /// interval, then again until it is after `today`, so completing a
    /// long-overdue weekly task yields next week, not a stack of missed ones.
    static func nextDate(from base: String, rule: TaskRepeat, today: String) -> String {
        var candidate = advance(base, rule)
        var steps = 0
        while candidate <= today, steps < 10_000 {
            candidate = advance(candidate, rule)
            steps += 1
        }
        return candidate
    }

    /// The next occurrence's words: the due date advanced in place (from
    /// `today` when there was none, appended), the repeat token unchanged.
    static func nextContent(_ content: String, rule: TaskRepeat, today: String) -> String {
        let ns = content as NSString
        if let stamp = TaskDates.dueStamp(content) {
            return ns.replacingCharacters(in: stamp.link, with: "[[\(nextDate(from: stamp.date, rule: rule, today: today))]]")
        }
        let trimmed = content.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
        return "\(trimmed) [[\(nextDate(from: today, rule: rule, today: today))]]"
    }

    /// The line to append when the task `raw` (from its `[`) is completed:
    /// `+ [ ] words`, in the round syntax Kore writes; nil without a rule.
    static func spawnLine(afterCompleting raw: String, today: String = TaskDates.iso.string(from: .now)) -> String? {
        var content = String(raw.dropFirst(3))
        if content.first == " " || content.first == "\t" { content.removeFirst() }
        guard let rule = parse(content) else { return nil }
        // An id names one task: the next one gets its own.
        content = TaskStamps.withoutID(content)
        return "+ [ ] " + nextContent(content, rule: rule, today: today)
    }

    /// The edit that adds the next occurrence of every `@repeat` task ticked
    /// between `previous` and `text`, at the end of the note after a blank
    /// line; nil when none was (`nextOccurrenceAppends`, `appendBlock`). A
    /// tick moves nothing, so a task is the same one while its offset and
    /// words are. Every place that ticks a task applies it: the Tasks tab,
    /// and the editors on iPhone and Mac.
    static func occurrences(from previous: String, to text: String, today: String = TaskDates.iso.string(from: .now)) -> (range: NSRange, text: String)? {
        guard previous != text, previous.range(of: "@repeat(", options: .caseInsensitive) != nil else { return nil }
        let before = Dictionary(uniqueKeysWithValues: IndexedNote(path: "", source: previous, layout: .standard).tasks.map { ($0.offset, $0) })
        let added = IndexedNote(path: "", source: text, layout: .standard).tasks.compactMap { task -> String? in
            guard task.checked, let old = before[task.offset], !old.checked, old.raw.dropFirst(3) == task.raw.dropFirst(3) else { return nil }
            return spawnLine(afterCompleting: task.raw, today: today)
        }
        guard !added.isEmpty else { return nil }
        let ns = text as NSString
        let first = ns.range(of: "\n").location
        let newline = first != NSNotFound && first > 0 && ns.character(at: first - 1) == 13 ? "\r\n" : "\n"
        var end = ns.length
        while end > 0, Unit.isWhite(Int(ns.character(at: end - 1))) { end -= 1 }
        return (NSRange(location: end, length: ns.length - end), added.map { newline + newline + $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined() + newline)
    }

    /// `text` without the occurrence that ticking the task `raw` added, for
    /// an Undo of that tick; nil when it no longer ends the note as it was
    /// written, so one edited or followed by new words stays.
    static func removingOccurrence(of raw: String, from text: String, today: String = TaskDates.iso.string(from: .now)) -> String? {
        guard let line = spawnLine(afterCompleting: raw, today: today)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        for newline in ["\n", "\r\n"] {
            let block = newline + newline + line + newline
            if text.hasSuffix(block) { return String(text.dropLast(block.count)) + newline }
        }
        return nil
    }
}

extension TaskItem {
    /// The task's repeat rule, from its `@repeat(...)` token.
    var repeatRule: TaskRepeat? { TaskRepeats.parse(raw) }
}
