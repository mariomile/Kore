import Foundation

/// Meowdown's typing rules, on the raw Markdown line (Tauri's editor is the
/// spec): the plain-text substitutions (substitution.ts: `->` → `→`, …, on a
/// typed space or at Return, never in code; `--` → `—` only for who asks for
/// it, Settings > Writing) and the task input
/// rules (listInputRules: `[] ` and `[x] ` start a task, `+ ` a circle task, and
/// `1. ` or `- ` before an item's words change its kind).
/// Pure, so the Mac and iPhone editors apply the same edits.
enum TypingRules {
    /// A replacement in the offsets of the line's text before the caret.
    struct Edit: Equatable {
        let range: NSRange
        let replacement: String
        /// The text it replaces: Backspace right after a substitution puts it back.
        let original: String
        /// Backspace undoes it (substitutions; task markers are whole blocks).
        let undoable: Bool
    }

    private static let longDash = "—"

    /// SUBSTITUTION_RULES, in order: the first that matches wins.
    private static let substitutions: [(pattern: String, replacement: String)] = [
        (#"<-"#, "←"),
        (#"(?<!-)->"#, "→"),
        (#"\(c\)"#, "©"),
        (#"\(r\)"#, "®"),
        (#"1/2"#, "½"),
        (#"\+/-"#, "±"),
        (#"!="#, "≠"),
        (#"<<"#, "«"),
        (#">>"#, "»"),
        // Not in `<!--`; never after dashes alone at the line's start
        // (`- -`, `---` are list markers and rules): checked in code, as
        // ICU has no unbounded lookbehind.
        (#"(?<!<!)--"#, longDash),
    ]

    private static let typed = substitutions.map { rule in
        (try! NSRegularExpression(pattern: "(?:\(rule.pattern))\\s$"), rule.replacement)
    }
    private static let atEnd = substitutions.map { rule in
        (try! NSRegularExpression(pattern: "(?:\(rule.pattern))$"), rule.replacement)
    }
    private static let task = try! NSRegularExpression(pattern: #"^([ \t]*)(?:([-*+]) )?\[([ xX]?)\]\s$"#)
    private static let circle = try! NSRegularExpression(pattern: #"^([ \t]*)\+\s$"#)
    /// Another kind's marker typed before an item's words: `1. ` in a bullet, `- ` in a number.
    private static let otherKind = try! NSRegularExpression(
        pattern: #"^([ \t]*)(?:(?:[-*+] (?:\#(TaskMarks.box) )?)(\d{1,3}\. )|(?:[-*+] \#(TaskMarks.box)|\d+\.) ([-*] ))$"#)
    /// A list item's marker: Meowdown's text starts after it.
    private static let itemMarker = try! NSRegularExpression(pattern: #"^[ \t]*(?:(?:[-*+]|\d+[.)]) (?:\#(TaskMarks.box) )?)?"#)
    private static let dashes = try! NSRegularExpression(pattern: #"^(?:-[ \t]*)+$"#)

    /// After a typed space or tab: `before` is the line up to the caret,
    /// the whitespace included.
    static func afterSpace(_ before: String, joinsDashes: Bool) -> Edit? {
        let ns = before as NSString
        let whole = NSRange(location: 0, length: ns.length)
        if let m = task.firstMatch(in: before, range: whole) {
            let indent = ns.substring(with: m.range(at: 1))
            let marker = m.range(at: 2).location == NSNotFound ? "-" : ns.substring(with: m.range(at: 2))
            let box = ns.substring(with: m.range(at: 3)).lowercased() == "x" ? "[x]" : "[ ]"
            let replacement = "\(indent)\(marker) \(box) "
            guard replacement != before else { return nil }
            return Edit(range: whole, replacement: replacement, original: before, undoable: false)
        }
        if let m = circle.firstMatch(in: before, range: whole) {
            return Edit(range: whole, replacement: ns.substring(with: m.range(at: 1)) + "+ [ ] ", original: before, undoable: false)
        }
        if let match = otherKind.firstMatch(in: before, range: whole) {
            let marker = match.range(at: match.range(at: 2).location == NSNotFound ? 3 : 2)
            return Edit(range: whole, replacement: ns.substring(with: match.range(at: 1)) + ns.substring(with: marker), original: before, undoable: false)
        }
        return substitution(before, rules: typed, joinsDashes: joinsDashes, suffix: " ", undoable: true)
    }

    /// At Return: `before` is the line up to the caret.
    static func atReturn(_ before: String, joinsDashes: Bool) -> Edit? {
        substitution(before, rules: atEnd, joinsDashes: joinsDashes, suffix: "", undoable: false)
    }

    /// Cmd-Shift-Return (Meowdown's rotateCircleTask): the marker a line
    /// takes next. Anything becomes an open circle task, then a ticked one,
    /// then a bullet.
    static func circled(_ marker: String) -> String {
        switch marker.lowercased() {
        case "+ [ ] ", "+ [/] ", "+ [>] ": "+ [x] "
        case "+ [x] ", "+ [-] ": "- "
        default: "+ [ ] "
        }
    }

    /// Cmd-Shift-K (Meowdown's openWikilinkMenu): `[[` and the selected
    /// words as a reader sees them, the caret after them. Nil when they span
    /// lines or open a link already.
    static func wikilink(over words: String) -> String? {
        guard !words.contains("\n"), !words.hasPrefix("[[") else { return nil }
        return "[[" + (words.hasPrefix("[") ? String(words.dropFirst()) : words)
    }

    private static let pastedOnItem = try! NSRegularExpression(pattern: #"^([ \t]*)([-*+] |\d+\. )(?:\#(TaskMarks.box) )?"#)
    private static let listLine = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d+\.) "#)

    /// Several lines pasted at `caret` on the list item `line` (Meowdown's
    /// plainTextToSlice): plain lines stay in that item, each indented to
    /// its text; list lines keep their nesting under the item's indent, in
    /// place of an empty item (`replacesItem`). A line copied whole, its end
    /// with it, doesn't break the item's words in two. Nil when `line` is no
    /// list item or the paste has no line end.
    static func pasteInItem(_ pasted: String, line: String, caret: Int) -> (text: String, replacesItem: Bool)? {
        let ns = line as NSString
        // Before the item's text (its marker is hidden there) the paste is a plain one.
        guard let item = pastedOnItem.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)), caret >= item.range.length else { return nil }
        let isBlank = { (l: String) in l.trimmingCharacters(in: .whitespaces).isEmpty }
        var lines = pasted.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        while lines.count > 1, isBlank(lines[lines.count - 1]) { lines.removeLast() }
        while lines.count > 1, isBlank(lines[0]) { lines.removeFirst() }
        guard pasted.contains(where: \.isNewline), !isBlank(lines[0]) else { return nil }
        let indent = ns.substring(with: item.range(at: 1))
        let indented = { (by: String, l: String) in isBlank(l) ? "" : by + l }
        let isListLine = { (l: String) in listLine.firstMatch(in: l, range: NSRange(location: 0, length: (l as NSString).length)) != nil }
        // Under a list line, an indented one is that item's own text.
        if isListLine(lines[0]), lines.allSatisfy({ isBlank($0) || isListLine($0) || $0.first == " " || $0.first == "\t" }) {
            let block = lines.map { indented(indent, $0) }.joined(separator: "\n")
            let isEmpty = item.range.length == ns.length && caret == ns.length
            return (isEmpty ? block : "\n" + block, isEmpty)
        }
        // A task's lines start under its box, not its words, as Meowdown writes them.
        let inside = indent + String(repeating: " ", count: item.range(at: 2).length)
        return (([lines[0]] + lines.dropFirst().map { indented(inside, $0) }).joined(separator: "\n"), false)
    }

    private static func substitution(_ before: String, rules: [(NSRegularExpression, String)], joinsDashes: Bool, suffix: String, undoable: Bool) -> Edit? {
        let ns = before as NSString
        for (regex, replacement) in rules where joinsDashes || replacement != longDash {
            guard let m = regex.firstMatch(in: before, range: NSRange(location: 0, length: ns.length)) else { continue }
            let lead = ns.substring(to: m.range.location)
            // Inline code keeps what was typed.
            if lead.filter({ $0 == "`" }).count % 2 == 1 { return nil }
            if replacement == longDash, onlyDashes(lead) { continue }
            return Edit(range: m.range, replacement: replacement + suffix, original: ns.substring(with: m.range), undoable: undoable)
        }
        return nil
    }

    /// Dashes alone from the start of the line's text, a list marker aside.
    private static func onlyDashes(_ lead: String) -> Bool {
        let ns = lead as NSString
        let marker = itemMarker.firstMatch(in: lead, range: NSRange(location: 0, length: ns.length))?.range.length ?? 0
        let text = ns.substring(from: marker)
        return dashes.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }
}
