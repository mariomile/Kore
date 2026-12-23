import Foundation

/// The marks a shared task's line carries for the user and their agents
/// (packages/core/src/tasks/shared-task.ts):
///
///     - [?] Proposal for Lume @ada [[2026-12-22]] #approve ^t7k2m9
///
/// `@ada` is who has it (nobody: the user's own), `#approve` says only the
/// user may close it, and `^id` finds it again after an edit or a move.
struct TaskStamps: Equatable {
    var assignee: String?
    var needsApproval = false
    /// The `^id` that ends the line.
    var id: String?

    /// A name in task syntax, without its `@`.
    static let name = #"\p{L}[\p{L}\p{N}_-]*"#
    /// What may close any task line: a repeat rule, `#tags`, `[[Project]]` links.
    static let closing = #"@repeat\([^)\n]*\)|#[^\s#]+|\[\[[^\]\n]+\]\]"#

    /// Only a name among the closing stamps is an assignee: "ask @ada about it" mentions her.
    private static let owner = try! NSRegularExpression(
        pattern: #"(?:^|[ \t])@(\#(name))(?=(?:[ \t]+(?:\#(closing)|@\d{1,2}:\d{2}|!{1,2}))*[ \t\r]*$)"#)
    private static let approve = try! NSRegularExpression(pattern: #"(?:^|[ \t])#approve(?![\p{L}\p{N}_/-])"#, options: .caseInsensitive)
    /// What stays last on the line when a date is written.
    private static let tail = try! NSRegularExpression(pattern: #"(?:[ \t]+#approve)?(?:[ \t]+\^[\da-z-]{4,})?[ \t]*$"#, options: .caseInsensitive)

    init(assignee: String? = nil, needsApproval: Bool = false, id: String? = nil) {
        self.assignee = assignee
        self.needsApproval = needsApproval
        self.id = id
    }

    /// The stamps on a task's line, from its box or from its first word.
    init(_ line: String) {
        let bare = Self.withoutID(line)
        id = bare == line ? nil : BlockIds.id(of: line.trimmingCharacters(in: .newlines))
        assignee = Self.assignee(of: bare)?.name
        needsApproval = line.contains("#") && Self.first(Self.approve, in: bare) != nil
    }

    /// The name in assignee position on a line without its `^id`, and its place.
    private static func assignee(of line: String) -> (name: String, range: NSRange)? {
        guard line.contains("@"), let match = first(owner, in: line) else { return nil }
        let name = (line as NSString).substring(with: match.range(at: 1))
        return name.lowercased() == "repeat" ? nil : (name, match.range)
    }

    /// The line without any of them.
    static func removing(from line: String) -> String {
        var out = withoutID(line)
        if let owner = assignee(of: out) { out = (out as NSString).replacingCharacters(in: owner.range, with: "") }
        return removing(approve, from: out)
    }

    /// The line without its `#approve`.
    static func approving(_ line: String) -> String { removing(approve, from: line) }

    /// The line given to `name`, nil for the user. The name goes before the
    /// due date, where every version of Kore still reads the date.
    static func assigning(_ name: String?, in line: String) -> String {
        var bare = line
        if let owner = assignee(of: withoutID(bare)) { bare = (bare as NSString).replacingCharacters(in: owner.range, with: "") }
        guard let name else {
            // The words may end with a name of their own: a full stop keeps it one.
            guard let mention = assignee(of: withoutID(bare)) else { return bare }
            return (bare as NSString).replacingCharacters(in: NSRange(location: NSMaxRange(mention.range), length: 0), with: ".")
        }
        let (head, tail) = splitTail(bare)
        guard let stamp = TaskDates.dueStamp(head) else { return "\(head) @\(name)\(tail)" }
        let ns = head as NSString
        let before = ns.substring(to: stamp.link.location).trimmingCharacters(in: .whitespaces)
        let named = "\(ns.substring(to: stamp.link.location).trimmingTrailingSpaces) @\(name) \(ns.substring(from: stamp.link.location))"
        // A date that opens the line has the words after it: the name goes last.
        return before.isEmpty || assignee(of: named) == nil ? "\(head) @\(name)\(tail)" : named + tail
    }

    /// `words` with a task's stamps put back on them. A name typed last hands
    /// the task over, unless the words ended with it before (`mention`):
    /// "Call @sam", which Ada has.
    static func stamping(_ words: String, with stamps: TaskStamps, mention: String? = nil) -> String {
        var typed = TaskStamps(words)
        var out = withoutID(words)
        if typed.assignee != nil, typed.assignee == mention { typed.assignee = nil } else if let owner = assignee(of: out) {
            out = (out as NSString).replacingCharacters(in: owner.range, with: "")
        }
        out = approving(out).trimmingTrailingSpaces
        if let name = typed.assignee ?? stamps.assignee { out += " @\(name)" }
        if typed.needsApproval || stamps.needsApproval { out += " #approve" }
        if let id = stamps.id ?? typed.id { out += " ^\(id)" }
        return out
    }

    /// A line with none of what puts a task on the list is a checklist's: a
    /// person, an id, a priority or a due date (`isListedTask`,
    /// packages/core/src/tasks/shared-task.ts).
    func lists(_ line: String) -> Bool {
        id != nil || assignee != nil || TaskMarks.priority(of: line) > 0 || TaskDates.dueStamp(line) != nil
    }

    /// `line`, from its box, with an id when nothing else keeps it on the list.
    static func listing(_ line: String) -> String {
        TaskStamps(line).lists(line) ? line : line.trimmingTrailingSpaces + " ^\(BlockIds.newId())"
    }

    /// What was typed as an agent's name, as a task can hold it: "Ada Bot"
    /// is `Ada-Bot`. Nil when it is no name, or one the task tools give the
    /// user and the caller (`slugOf`, packages/core/src/tasks/task-vault.ts).
    static func naming(_ typed: String) -> String? {
        let words = typed.split { $0.isWhitespace || $0 == "@" }.joined(separator: "-")
        guard words.range(of: "^\(name)$", options: .regularExpression) != nil, !["repeat", "user", "me"].contains(words.lowercased()) else { return nil }
        return words
    }

    /// `line` parted before its closing `#approve` and `^id`.
    static func splitTail(_ line: String) -> (head: String, tail: String) {
        let ns = line as NSString
        guard let match = first(tail, in: line) else { return (line, "") }
        return (ns.substring(to: match.range.location), ns.substring(from: match.range.location).trimmingTrailingSpaces)
    }

    /// The line without the `^id` that ends it.
    static func withoutID(_ line: String) -> String {
        guard line.contains("^") else { return line }
        let bare = line.trimmingCharacters(in: .newlines)
        guard let start = BlockIds.hiddenTail(bare)?.start else { return line }
        return (bare as NSString).substring(to: start)
    }

    private static func first(_ pattern: NSRegularExpression, in text: String) -> NSTextCheckingResult? {
        pattern.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }

    private static func removing(_ pattern: NSRegularExpression, from text: String) -> String {
        pattern.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "")
    }
}

private extension String {
    var trimmingTrailingSpaces: String { replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression) }
}

extension TaskItem {
    var stamps: TaskStamps { TaskStamps(raw) }
    /// Who has it; nil for the user's own.
    var assignee: String? { raw.contains("@") ? stamps.assignee : nil }
    /// Finished by an agent, waiting for the user's ok.
    var waitsForApproval: Bool { raw.hasPrefix("[?]") }
    var isInProgress: Bool { raw.hasPrefix("[/]") }
}
