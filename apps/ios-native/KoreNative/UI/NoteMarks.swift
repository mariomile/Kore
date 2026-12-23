import Foundation

/// The Obsidian marks both editors draw the same way (Foundation only, as
/// `EditorSyntax`): a task's state by its box's mark, `%%comments%%` kept
/// out of sight, `[^1]` footnotes as small numbers with their words a hover
/// or a tap away. The file never changes: these are only how it reads.
enum NoteMarks {
    // MARK: Task states

    /// A task's state is its box's mark, with Obsidian's meanings (core draws
    /// them checked; the Tasks plugin and Minimal give them these), and
    /// Kore's own `[?]`: an agent finished it and the user has to say yes.
    enum TaskState: CaseIterable, Equatable {
        case todo, progress, done, deferred, cancelled, waiting

        /// What the box's menu offers: only an agent puts a task up for approval.
        static let choices = allCases.filter { $0 != .waiting }

        init?(mark: String) {
            switch mark {
            case " ": self = .todo
            case "x", "X": self = .done
            case "/": self = .progress
            case "-": self = .cancelled
            case ">": self = .deferred
            case "?": self = .waiting
            default: return nil
            }
        }

        /// The mark written between the brackets.
        var mark: String {
            switch self {
            case .todo: " "
            case .done: "x"
            case .progress: "/"
            case .cancelled: "-"
            case .deferred: ">"
            case .waiting: "?"
            }
        }

        /// Left behind: a done or cancelled task reads muted.
        var isClosed: Bool { TaskMarks.isClosed(mark) }

        /// A click or a tap on the box: an open task is done, a closed one open again.
        var toggled: TaskState { isClosed ? .todo : .done }

        /// Its name in the box's menu.
        var title: String {
            switch self {
            case .todo: "To do"
            case .progress: "In progress"
            case .done: "Done"
            case .deferred: "Deferred"
            case .waiting: "To approve"
            case .cancelled: "Cancelled"
            }
        }

        /// The box as one character, where a note is only read (an embed's
        /// card, a preview, an answer).
        var sign: String {
            switch self {
            case .todo: "○"
            case .progress: "◐"
            case .done: "✓"
            case .deferred: "→"
            case .waiting: "◎"
            case .cancelled: "✕"
            }
        }

        /// The state of the box in a line's marker (`- [/] `).
        init?(marker: some StringProtocol) {
            guard let open = marker.firstIndex(of: "[") else { return nil }
            self.init(mark: String(marker[marker.index(after: open)...].prefix(1)))
        }

        /// The small pill after an open task's words: what its box alone can't say.
        var pill: String? {
            switch self {
            case .progress: "in progress"
            case .deferred: "deferred"
            case .waiting: "to approve"
            default: nil
            }
        }
    }

    /// A task's box with any of its marks, for a line's pattern (no capture).
    static let box = TaskMarks.box

    /// The task's state when `marker` (a list marker as typed, indent
    /// included) has a box, for the next item: Return starts it open.
    static func openMarker(_ marker: String) -> String {
        marker.replacingOccurrences(of: #"\[[xX/?>-]\]"#, with: "[ ]", options: .regularExpression)
    }

    // MARK: Comments

    /// `%%words%%` on one line: out of sight, as Obsidian keeps it; the
    /// caret's line shows it muted.
    static let comment = try! NSRegularExpression(pattern: #"%%(?!%)(.+?)%%"#)

    /// A line that is only a comment folds away with it.
    static func isCommentLine(_ line: String) -> Bool {
        guard line.contains("%%") else { return false }
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("%%"), t.hasSuffix("%%"), t.count > 4 else { return false }
        let ns = t as NSString
        return comment.firstMatch(in: t, range: NSRange(location: 0, length: ns.length))?.range.length == ns.length
    }

    /// Code or a comment: whichever opens first holds the other.
    private static let codeOrComment = try! NSRegularExpression(pattern: "`[^`\\n]+`|" + comment.pattern)

    /// The `%%comments%%` in `range`; a `%%` inside code is code.
    static func comments(in text: NSString, _ range: NSRange) -> [NSRange] {
        guard text.range(of: "%%", options: .literal, range: range).location != NSNotFound else { return [] }
        return codeOrComment.matches(in: text as String, range: range).map(\.range).filter { text.character(at: $0.location) == percent }
    }

    private static let percent = unichar(UInt8(ascii: "%"))

    // MARK: Reading

    /// A line as it reads: its comments gone, each footnote's id as
    /// `footnote` gives it. Code keeps both.
    static func reading(line: String, footnote number: (String) -> String) -> String {
        guard line.contains("%%") || line.contains("[^") else { return line }
        let ns = line as NSString, all = NSRange(location: 0, length: ns.length)
        let held = codeOrComment.matches(in: line, range: all).map(\.range)
        var edits = held.filter { ns.character(at: $0.location) == percent }.map { ($0, "") }
        for m in footnote.matches(in: line, range: all) where !held.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) {
            edits.append((m.range, number(ns.substring(with: m.range(at: 1)))))
        }
        let out = NSMutableString(string: line)
        for (range, words) in edits.sorted(by: { $0.0.location > $1.0.location }) { out.replaceCharacters(in: range, with: words) }
        return out as String
    }

    /// A note's Markdown for a place that only reads it (an embed's card, a
    /// link's peek): no comments, footnotes as raised numbers. Code fences
    /// stay as written.
    static func reading(_ markdown: String) -> String {
        guard markdown.contains("%%") || markdown.contains("[^") else { return markdown }
        var fenced = false
        return markdown.components(separatedBy: "\n").compactMap { line -> String? in
            let start = line.trimmingCharacters(in: .whitespaces)
            if start.hasPrefix("```") || start.hasPrefix("~~~") { fenced.toggle(); return line }
            if fenced || isCommentLine(line) { return fenced ? line : nil }
            guard let note = definition(line) else { return reading(line: line, footnote: raised) }
            return raised(note.id) + " " + reading(line: (line as NSString).substring(from: note.words), footnote: raised)
        }.joined(separator: "\n")
    }

    /// A footnote's id as text: a number raised, a name in brackets.
    private static func raised(_ id: String) -> String {
        let digits = Array("⁰¹²³⁴⁵⁶⁷⁸⁹")
        let values = id.compactMap { $0.isASCII ? $0.wholeNumberValue : nil }
        return values.count == id.count ? String(values.map { digits[$0] }) : "(\(id))"
    }

    // MARK: Footnotes

    /// A footnote reference, `[^1]` or `[^note]`, never its definition.
    static let footnote = try! NSRegularExpression(pattern: #"\[\^([A-Za-z0-9_-]+)\](?!:)"#)

    /// `[^1]: words` at a line's start: the footnote's id and where its words start.
    static func definition(_ line: String) -> (id: String, label: NSRange, words: Int)? {
        guard line.contains("[^") else { return nil }
        let ns = line as NSString
        guard let m = definitionLine.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (ns.substring(with: m.range(at: 1)), m.range(at: 1), m.range.length)
    }

    /// Every footnote's words in `text`, by id (the first definition wins, as Obsidian).
    static func definitions(in text: String) -> [String: String] {
        guard text.contains("[^") else { return [:] }
        var out: [String: String] = [:]
        let ns = text as NSString
        let fences = BlockModel.fences(in: ns)
        for m in definitionAnywhere.matches(in: text, range: NSRange(location: 0, length: ns.length))
        where !fences.contains(where: { NSLocationInRange(m.range.location, $0) }) {
            let id = ns.substring(with: m.range(at: 1))
            if out[id] == nil { out[id] = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces) }
        }
        return out
    }

    /// Where `[^id]:` is defined, without its newline.
    static func definitionRange(_ id: String, in text: NSString) -> NSRange? {
        var found: NSRange?
        let fences = BlockModel.fences(in: text)
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byLines) { line, range, _, stop in
            if let line, NoteMarks.definition(line)?.id == id, !fences.contains(where: { NSLocationInRange(range.location, $0) }) { found = range; stop.pointee = true }
        }
        return found
    }

    private static let definitionLine = try! NSRegularExpression(pattern: #"^[ \t]*\[\^([A-Za-z0-9_-]+)\]:[ \t]*"#)
    private static let definitionAnywhere = try! NSRegularExpression(pattern: #"(?m)^[ \t]*\[\^([A-Za-z0-9_-]+)\]:[ \t]*(.*)$"#)
}

extension TaskItem {
    /// What its box says.
    var state: NoteMarks.TaskState { NoteMarks.TaskState(marker: raw) ?? .todo }
}
