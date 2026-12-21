import Foundation

/// The Obsidian marks both editors draw the same way (Foundation only, as
/// `EditorSyntax`): a task's state by its box's mark, `%%comments%%` kept
/// out of sight, `[^1]` footnotes as small numbers with their words a hover
/// or a tap away. The file never changes: these are only how it reads.
enum NoteMarks {
    // MARK: Task states

    /// A task's state is its box's mark, with Obsidian's meanings (core draws
    /// them checked; the Tasks plugin and Minimal give them these).
    enum TaskState: CaseIterable, Equatable {
        case todo, progress, done, deferred, cancelled

        init?(mark: String) {
            switch mark {
            case " ": self = .todo
            case "x", "X": self = .done
            case "/": self = .progress
            case "-": self = .cancelled
            case ">": self = .deferred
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
            case .cancelled: "Cancelled"
            }
        }

        /// The small pill after an open task's words: what its box alone can't say.
        var pill: String? {
            switch self {
            case .progress: "in progress"
            case .deferred: "deferred"
            default: nil
            }
        }
    }

    /// A task's box with any of its marks, for a line's pattern (no capture).
    static let box = TaskMarks.box

    /// The task's state when `marker` (a list marker as typed, indent
    /// included) has a box, for the next item: Return starts it open.
    static func openMarker(_ marker: String) -> String {
        marker.replacingOccurrences(of: #"\[[xX/>-]\]"#, with: "[ ]", options: .regularExpression)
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
