import Foundation

/// One dated line under a task: who wrote it, when, and what.
struct TaskComment: Hashable, Sendable {
    /// `YYYY-MM-DD HH:MMZ`, in UTC.
    let at: String
    let by: String
    let text: String

    /// How the user signs in the note, so an agent reads who it was.
    static let user = "User"
    private static let line = try! NSRegularExpression(pattern: #"^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}Z), ([^:]{1,60}): (.*)$"#)

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm'Z'"
        return formatter
    }()

    init?(_ words: String) {
        // Every line of every note under a task is asked: digits first.
        guard let first = words.utf8.first, (48...57).contains(first) else { return nil }
        let ns = words as NSString
        guard let match = Self.line.firstMatch(in: words, range: NSRange(location: 0, length: ns.length)) else { return nil }
        (at, by, text) = (ns.substring(with: match.range(at: 1)), ns.substring(with: match.range(at: 2)), ns.substring(with: match.range(at: 3)))
    }

    /// What the user says now.
    init(saying text: String, now: Date) {
        at = Self.stamp.string(from: now)
        by = Self.user
        self.text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    var date: Date? { Self.stamp.date(from: at) }
    var isUser: Bool { by == Self.user }
    var markdown: String { "\(at), \(by): \(text)" }
}

/// What is nested under a task's line: its details and comments, without the
/// tasks nested there and what is under them (`readSharedTasks`).
struct TaskThread: Equatable, Sendable {
    private(set) var details: [String] = []
    private(set) var comments: [TaskComment] = []
    /// The words under the task end here, before its first subtask: where a comment goes.
    private(set) var end: Int

    private static let taskLine = try! NSRegularExpression(pattern: #"^[ \t]*(?:[-*+]|\d+[.)])[ \t]+\#(TaskMarks.box)(?:[ \t]|$)"#)
    /// A line that starts a block of its own; any other continues the paragraph above it.
    private static let blockStart = try! NSRegularExpression(pattern: #"^[ \t]*(?:(?:[-*+]|\d+[.)])[ \t]|#{1,6}[ \t]|>|```|~~~|\||(?:[-*_][ \t]*){3,}$)"#)
    /// Opens fenced code, in a list item too (`FENCE_RE`, block-ids.ts): a box in it is a sample.
    private static let fence = try! NSRegularExpression(pattern: #"^[ \t]*(?:(?:[-*+]|\d+[.)])[ \t]+)*(`{3,}|~{3,})"#)
    private static let bullet = try! NSRegularExpression(pattern: #"^[ \t]*(?:[-*+]|\d+[.)])[ \t]+"#)

    /// The thread of the task whose line holds `offset`.
    init(at offset: Int, in source: NSString) {
        let line = source.lineRange(for: NSRange(location: offset, length: 0))
        end = NSMaxRange(line)
        let depth = Self.indent(source.substring(with: line))
        var next = end, last = end, wraps = true, foundSubtask = false, subtask: Int?, open: String?
        while next < source.length {
            let range = source.lineRange(for: NSRange(location: next, length: 0))
            next = NSMaxRange(range)
            let text = source.substring(with: range).trimmingCharacters(in: .newlines)
            if text.allSatisfy(\.isWhitespace) { wraps = false; continue }
            let indent = Self.indent(text)
            if indent <= depth, !(wraps && !Self.matches(Self.blockStart, text)) { break }
            if let outer = subtask, indent <= outer, range.location != last || Self.matches(Self.blockStart, text) { subtask = nil }
            defer { last = next }
            let isCode = Self.isFenced(text, &open)
            if subtask != nil { continue }
            if !isCode, Self.matches(Self.taskLine, text) {
                if !foundSubtask { foundSubtask = true; end = range.location }
                subtask = indent
                continue
            }
            if !foundSubtask { end = next }
            let words = Self.bullet.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "")
                .trimmingCharacters(in: .whitespaces)
            if let comment = TaskComment(words) { comments.append(comment) } else if !words.isEmpty { details.append(words) }
        }
    }

    /// Whether `line` is fenced code, given the fence `open` above it.
    private static func isFenced(_ line: String, _ open: inout String?) -> Bool {
        if let mark = open {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix(mark) { open = nil }
            return true
        }
        guard let match = fence.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) else { return false }
        open = (line as NSString).substring(with: match.range(at: 1))
        return true
    }

    /// Whether `other` says the same under the task: its details and what was
    /// said, wherever it sits by now.
    func reads(as other: TaskThread) -> Bool { details == other.details && comments == other.comments }

    /// The step an agent still has to do once the user approves (`Then: …`).
    var lastStep: String? {
        details.first { $0.lowercased().hasPrefix("then: ") }.map { String($0.dropFirst(6)) }
    }

    /// The notes linked from the details and the comments, each once, as
    /// written between the brackets. A day is no note to open.
    var links: [String] {
        var seen: Set<String> = []
        return (details + comments.map(\.text)).flatMap { line in
            let ns = line as NSString
            return Self.link.matches(in: line, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
        }
        .filter { TaskDates.iso.date(from: $0) == nil && seen.insert($0).inserted }
    }

    private static let link = try! NSRegularExpression(pattern: #"\[\[([^\]\n]+)\]\]"#)

    /// The details without the last step.
    var notes: [String] { details.filter { !$0.lowercased().hasPrefix("then: ") } }

    private static func matches(_ pattern: NSRegularExpression, _ text: String) -> Bool {
        pattern.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    private static func indent(_ line: String) -> Int {
        line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }
}

/// What the user does with a task that an agent has, or gives to one.
enum TaskStep: Equatable, Sendable {
    /// Closes finished work, or sends it back to the agent for its last step:
    /// the one in `seen`, what the user had on screen. The note may ask for
    /// something else by now, and that is never approved.
    case approve(seen: TaskThread)
    case sendBack(String)
    /// To an agent, or to the user with nil.
    case handOver(to: String?, String)
    case comment(String)
}

extension TaskStep {
    /// What a notice says once the step is in the note; nil for a comment,
    /// which shows by itself. An approval is there only as it was seen.
    func outcome(for task: TaskItem) -> String? {
        switch self {
        case .approve(let seen): seen.lastStep.map { "Approved. Then: \($0)" } ?? "Approved and closed"
        case .sendBack: "Sent back to \(task.assignee.map { TaskPerson.name(of: $0) } ?? "the agent")"
        case .handOver(let agent, _): agent.map { "Handed to \(TaskPerson.name(of: $0))" } ?? "It’s yours now"
        case .comment: nil
        }
    }
}

extension Vault {
    /// What is written under `task`.
    func thread(of task: TaskItem) throws -> TaskThread {
        let source = try read(task.notePath)
        return TaskThread(at: try offset(of: task, in: source), in: source as NSString)
    }

    /// Takes `step` on the task in its note.
    func take(_ step: TaskStep, on task: TaskItem, now: Date = .now) throws -> NoteChange {
        try edit(task.notePath) { try Self.taking(step, at: offset(of: task, in: $0), in: $0, now: now) }
    }

    private static func taking(_ step: TaskStep, at offset: Int, in source: String, now: Date) throws -> String {
        switch step {
        case .approve(let seen):
            guard TaskThread(at: offset, in: source as NSString).reads(as: seen) else { throw TaskError.stale }
            return approving(at: offset, in: source, now: now)
        case .sendBack(let why):
            return saying(why, at: offset, in: marking("[/]", at: offset, in: source), now: now)
        case .handOver(let name, let why):
            let given = rewriting(at: offset, in: marking("[ ]", at: offset, in: source)) { TaskStamps.listing(TaskStamps.assigning(name, in: $0)) }
            return saying(why, at: offset, in: given, now: now)
        case .comment(let words):
            return saying(words, at: offset, in: source, now: now)
        }
    }

    private static func approving(at offset: Int, in source: String, now: Date) -> String {
        // The next occurrence of a repeating task waits for an ok too:
        // it is made while the line still asks for one.
        let left = TaskThread(at: offset, in: source as NSString).lastStep != nil
        let closed = marking(left ? "[/]" : "[x]", at: offset, in: source)
        let text = left ? saying("Approved", at: offset, in: closed, now: now)
            : TaskRepeats.occurrences(from: source, to: closed).map { (closed as NSString).replacingCharacters(in: $0.range, with: $0.text) } ?? closed
        return rewriting(at: offset, in: text, TaskStamps.approving)
    }

    /// Whether the file at `path` says of the task whose box is at `offset`
    /// what `shown`, a page's text of it, does.
    private func stillSays(of offset: Int, in shown: String, _ path: String) -> Bool {
        let task = TaskText.extract(shown, path: path, title: "", modified: .distantPast, openOnly: true).first { $0.offset == offset }
        return task.flatMap { try? thread(of: $0) }?.reads(as: TaskThread(at: offset, in: shown as NSString)) == true
    }

    /// The edit that approves the waiting task whose box is at `offset` of
    /// `shown`, an open page's text of the note at `path`. Nil when the file
    /// is no longer `base`, what the page took in last, and says something
    /// else of the task: a page never approves what it doesn't show.
    func approval(at offset: Int, in shown: String, of path: String, base: String) -> (range: NSRange, text: String)? {
        guard (try? read(path)) ?? "" == base || stillSays(of: offset, in: shown, path) else { return nil }
        return Self.approval(at: offset, in: shown)
    }

    /// The same for a page that shows what the file says.
    static func approval(at offset: Int, in source: String, now: Date = .now) -> (range: NSRange, text: String) {
        let next = approving(at: offset, in: source, now: now) as NSString, was = source as NSString
        // The first change is the box itself.
        var kept = 0
        while kept < min(was.length, next.length) - offset, was.character(at: was.length - kept - 1) == next.character(at: next.length - kept - 1) { kept += 1 }
        return (NSRange(location: offset, length: was.length - kept - offset),
                next.substring(with: NSRange(location: offset, length: next.length - kept - offset)))
    }

    private static func marking(_ box: String, at offset: Int, in source: String) -> String {
        (source as NSString).replacingCharacters(in: NSRange(location: offset, length: 3), with: box)
    }

    /// The task's line, from its box on, through `change`; its ending kept.
    private static func rewriting(at offset: Int, in source: String, _ change: (String) -> String) -> String {
        let ns = source as NSString
        var start = 0, end = 0, contentsEnd = 0
        ns.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: offset, length: 0))
        let range = NSRange(location: offset, length: contentsEnd - offset)
        return ns.replacingCharacters(in: range, with: change(ns.substring(with: range)))
    }

    /// A comment of the user's under the task, before its subtasks.
    private static func saying(_ words: String, at offset: Int, in source: String, now: Date) -> String {
        let ns = source as NSString
        let line = ns.lineRange(for: NSRange(location: offset, length: 0))
        let lead = ns.substring(with: NSRange(location: line.location, length: offset - line.location))
        let outer = lead.prefix { $0 == " " || $0 == "\t" }
        let indent = outer + String(repeating: " ", count: lead.count - outer.count)
        let ending = source.contains("\r\n") ? "\r\n" : "\n"
        let at = TaskThread(at: offset, in: ns).end
        let opens = at > 0 && ns.character(at: at - 1) != 10 ? ending : ""
        return ns.replacingCharacters(in: NSRange(location: at, length: 0), with: "\(opens)\(indent)- \(TaskComment(saying: words, now: now).markdown)\(ending)")
    }
}
