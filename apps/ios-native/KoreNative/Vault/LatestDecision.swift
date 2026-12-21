import Foundation

/// A note's latest decision, for the About this note sheet: the last entry
/// under its last "Decisions" heading, as Tauri reads it
/// (packages/core/src/markdown/latest-decision.ts, ported line for line).
/// People and agents append decisions at the end of that section, so the
/// last list item, or the last paragraph when the section is prose, is the
/// newest one. A note without such a heading has none.
enum LatestDecision {
    private static let decisionHeading = try! NSRegularExpression(pattern: #"^#{1,6}\s+(?:.*\b)?(?:decisions?|decisioni|decisione|decided)\b"#, options: .caseInsensitive)
    private static let heading = try! NSRegularExpression(pattern: #"^(#{1,6})\s"#)
    private static let fence = try! NSRegularExpression(pattern: #"^\s*(?:```|~~~)"#)
    private static let listItem = try! NSRegularExpression(pattern: #"^(\s*)(?:[-+*]|\d+[.)])\s+(?:\#(TaskMarks.box)\s+)?(.*)$"#, options: .caseInsensitive)

    /// Longest decision the sheet quotes; the note itself holds the rest.
    static let maxLength = 220

    static func of(_ markdown: String) -> String? {
        let lines = withoutBlockIds(String(NoteText.splitFrontmatter(markdown).1)).components(separatedBy: "\n")
        guard let section = lastDecisionSection(lines), let entry = lastEntry(section) else { return nil }
        let text = plainInline(entry)
        guard !text.isEmpty else { return nil }
        let ns = text as NSString
        guard ns.length > maxLength else { return text }
        return trimEnd(ns.substring(to: maxLength)) + "…"
    }

    private static func test(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    /// The lines under the last decision heading, up to the next heading of its level or above.
    private static func lastDecisionSection(_ lines: [String]) -> [String]? {
        var found: [String]?
        var level = 0
        var inFence = false
        for line in lines {
            if test(fence, line) { inFence.toggle() }
            let match = inFence ? nil : heading.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length))
            if let match {
                let depth = match.range(at: 1).length
                if test(decisionHeading, line) {
                    found = []
                    level = depth
                    continue
                }
                if found != nil, depth <= level { level = 0 }
            }
            if found != nil, level > 0 { found?.append(line) }
        }
        return found
    }

    /// The section's newest entry: its last top-level list item, else its last paragraph.
    private static func lastEntry(_ section: [String]) -> String? {
        var lastItem: String?
        var itemIndent = Int.max
        for line in section {
            let ns = line as NSString
            guard let item = listItem.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
            let indent = item.range(at: 1).length
            if indent <= itemIndent {
                itemIndent = indent
                lastItem = ns.substring(with: item.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if let lastItem, !lastItem.isEmpty { return lastItem }
        let paragraphs = section
            .map { test(heading, $0) ? "" : $0 }
            .joined(separator: "\n")
            .replacingOccurrences(of: #"\n\s*\n"#, with: "\u{0}", options: .regularExpression)
            .components(separatedBy: "\u{0}")
            .map { $0.replacingOccurrences(of: #"\s*\n\s*"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !test(fence, $0) }
        return paragraphs.last
    }

    /// Link and emphasis markup gone, as sub-page.ts plainInline.
    static func plainInline(_ text: String) -> String {
        var s = text
        let wiki = try! NSRegularExpression(pattern: #"\[\[([^\[\]|]+)(?:\|([^\[\]]*))?\]\]"#)
        let ns = s as NSString
        var out = ""
        var cursor = 0
        for m in wiki.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            let label = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)) : ns.substring(with: m.range(at: 1))
            out += label.trimmingCharacters(in: .whitespacesAndNewlines)
            cursor = NSMaxRange(m.range)
        }
        out += ns.substring(from: cursor)
        s = out
        s = s.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)\s]*(?:\s+"[^"]*")?\)"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\*\*|__|~~|[*`]"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\(\s*\)"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Every hidden end-of-line `^id` (four or more characters) removed,
    /// fenced code left as it is, as block-ids.ts withoutBlockIds.
    static func withoutBlockIds(_ markdown: String) -> String {
        let tail = try! NSRegularExpression(pattern: #"(?:^|[ \t])\^[\da-z-]{4,}[ \t]*$"#, options: .caseInsensitive)
        let fenceOpen = try! NSRegularExpression(pattern: #"^ {0,3}(`{3,}|~{3,})"#)
        var kept: [String] = []
        var open: String?
        for line in markdown.components(separatedBy: "\n") {
            let ns = line as NSString
            let full = NSRange(location: 0, length: ns.length)
            if open == nil, let m = fenceOpen.firstMatch(in: line, range: full) {
                open = ns.substring(with: m.range(at: 1))
                kept.append(line)
                continue
            }
            if let fence = open {
                let marker = String(repeating: String(fence.first!), count: fence.count)
                if line.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(marker) { open = nil }
                kept.append(line)
                continue
            }
            guard let m = tail.firstMatch(in: line, range: full) else { kept.append(line); continue }
            let before = ns.substring(to: m.range.location)
            if before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            kept.append(trimEnd(before))
        }
        return kept.joined(separator: "\n")
    }

    private static func trimEnd(_ s: String) -> String {
        var s = s
        while let last = s.unicodeScalars.last, CharacterSet.whitespacesAndNewlines.contains(last) { s.unicodeScalars.removeLast() }
        return s
    }
}
