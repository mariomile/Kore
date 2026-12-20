import Foundation

/// The line a note shows under its title in lists: its first words, without
/// headings, code, comments and bare tag or link lines
/// (packages/core/src/markdown/preview-text.ts and preview-noise.ts).
enum PreviewText {
    private static let length = 120

    static func make(_ body: [UInt16], noise: [TextSpan], headings: [TextSpan], tables: [MarkdownNode], literals: [TextSpan]) -> String {
        let (written, scaffolding) = spans(body, literals)
        let noise = noise + written
        let words = PlainText(body, cuts: noise, literals: literals)
        let content = noise + tables.map { table in
            TextSpan(from: table.from, to: table.to, text: Array(" \(text(of: rows(table, words))) ".utf16))
        }
        let prose = PlainText(body, cuts: content + headings + scaffolding, literals: literals)(0, body.count)
        return snippet(prose.isEmpty ? PlainText(body, cuts: content, literals: literals)(0, body.count) : prose)
    }

    private static func snippet(_ text: [UInt16]) -> String {
        if text.count <= length { return TextRules.string(text) }
        var head = text.prefix(length)
        if let last = head.last, UTF16.isLeadSurrogate(last) { head.removeLast() }
        while let last = head.last, Unit.isWhite(Int(last)) { head.removeLast() }
        return TextRules.string(head) + "…"
    }

    private static func rows(_ table: MarkdownNode, _ words: PlainText) -> [[String]] {
        table.children.filter { $0.kind == .tableHeader || $0.kind == .tableRow }.map { row in
            var cells: [String] = []
            var cell: String?
            for (i, child) in row.children.enumerated() {
                if child.kind == .tableCell {
                    cell = words.string(child.from, child.to)
                } else if child.kind == .tableDelimiter {
                    if i > 0 { cells.append(cell ?? "") }
                    cell = nil
                }
            }
            return cells + [cell].compactMap { $0 }
        }
    }

    /// Two columns read as `Name: value`, more as their cells.
    private static func text(of rows: [[String]]) -> String {
        let lines = rows.first?.count == 2
            ? rows.dropFirst().compactMap { row -> String? in
                guard row.count >= 2, !row[0].isEmpty, !row[1].isEmpty else { return nil }
                return "\(row[0]): \(row[1])"
            }
            : rows.map { $0.filter { !$0.isEmpty }.joined(separator: ", ") }.filter { !$0.isEmpty }
        return lines.joined(separator: " · ")
    }

    // MARK: Noise

    /// What a node takes out of the preview, or nil.
    static func noise(_ node: MarkdownNode, _ body: [UInt16]) -> TextSpan? {
        switch node.kind {
        case .fencedCode, .codeBlock, .blockMath, .htmlBlock, .commentBlock, .processingInstructionBlock, .comment,
             .processingInstruction, .image, .wikiEmbed, .linkReference:
            return TextSpan(from: node.from, to: node.to)
        case .htmlTag:
            let start = body[node.from..<min(node.to, node.from + 8)].map { $0 | 32 }
            let isBreak = start.starts(with: "<br".utf16) && (start.count == 3 || !Unit.isWord(Int(body[node.from + 3])))
            return TextSpan(from: node.from, to: node.to, text: isBreak ? [32] : [])
        case .inlineCode:
            // Dataview's `= …` and `$= …`.
            var rest = body[node.from..<min(node.to, node.from + 8)].drop { $0 == 96 }
            rest = rest.drop { Unit.isWhite(Int($0)) }
            if rest.first == 36 { rest = rest.dropFirst() }
            return rest.first == 61 ? TextSpan(from: node.from, to: node.to) : nil
        default: return nil
        }
    }

    private static let lineStart = #"(?<![^\n\r  ])"#
    private static let lineEnd = #"(?![^\n\r  ])"#
    private static let lead = #"[ \t]*(?:>[ \t]*)*(?:[-*+][ \t]+)?"#
    private static let label = #"\p{L}[\p{L}\p{N}_-]*(?: [\p{L}\p{N}_-]+)?"#
    private static let templater = UnitPattern(#"<%[\s\S]*?%>"#)
    private static let comment = UnitPattern(#"%%[\s\S]*?%%"#)
    private static let callout = UnitPattern(lineStart + #"(?:[ \t]*>)+[ \t]*(\[![^\]\n]+\][+-]?)"#)
    private static let footnote = UnitPattern(
        lineStart + #"[ \t]*\[\^"# + UnitPattern.notSpace + #"\]]+\]:[^\n\r  ]*|\[\^"# + UnitPattern.notSpace + #"\]]+\]"#)
    private static let field = UnitPattern(lineStart + lead + label + #":(:)(?=[ \t])"#)
    /// A line made only of tags and links, maybe after a list marker and a
    /// `Label:`: filing, not words. Search snippets drop the same lines.
    static let filing = lead + "(?:" + label + #":[ \t]*)?(?:(?:#"# + UnitPattern.notSpace + "#]+|<?https?://" + UnitPattern.notSpace + #"]+)[ \t,]*)+"#
    private static let scaffolding = UnitPattern(filing + lineEnd)

    /// What other tools write into notes, and the lines made only of tags and
    /// links, read outside code.
    private static func spans(_ body: [UInt16], _ literals: [TextSpan]) -> (noise: [TextSpan], scaffolding: [TextSpan]) {
        var scanned = body
        for code in literals { for i in code.from..<min(code.to, scanned.count) { scanned[i] = 32 } }
        let has = { (a: UInt16, b: UInt16) in
            zip(scanned, scanned.dropFirst()).contains { $0 == a && $1 == b }
        }
        let text = NSString(units: scanned[...])
        var noise: [TextSpan] = []
        func add(_ pattern: UnitPattern, group: Int = 0) {
            noise += pattern.all(text).map { TextSpan(from: $0.range(at: group).location, to: $0.range(at: group).upperBound) }
        }
        if has(60, 37) { add(templater) }
        if has(37, 37) { add(comment) }
        if has(91, 94) { add(footnote) }
        if has(91, 33) { add(callout, group: 1) }
        if has(58, 58) { add(field, group: 1) }

        var lines: [TextSpan] = []
        var start = 0
        while start < scanned.count {
            let end = scanned[start...].firstIndex { $0 == 10 || $0 == 13 || $0 == 0x2028 || $0 == 0x2029 } ?? scanned.count
            let line = scanned[start..<end]
            if line.contains(35) || line.contains(47), let length = scaffolding.length(in: text, at: start) {
                lines.append(TextSpan(from: start, to: start + length))
            }
            start = end + 1
        }
        return (noise, lines)
    }
}
