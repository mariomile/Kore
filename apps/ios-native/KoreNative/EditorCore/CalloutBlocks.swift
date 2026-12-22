import Foundation

/// Turn into: Callout and back, for iPhone and Mac. A callout is one block
/// (`BlockModel.whole`): what is inside it is quoted Markdown under the
/// `> [!NOTE]` line, so it stays a callout in Obsidian too.
extension BlockOps {
    typealias Edit = (range: NSRange, replacement: String)

    /// The edits, in text order, that turn `blocks` (in text order) into
    /// callouts. Blocks with nothing but blank lines between them share one
    /// callout and stay as written inside it; a block on its own gives it its
    /// words, without its marker, and the lines under it. A quote goes in
    /// whole. Atoms, callouts and pages (whose lines are the page) stay out.
    static func callouts(from blocks: [NSRange], in text: NSString, fences: [NSRange]? = nil) -> [Edit] {
        let fences = fences ?? BlockModel.fences(in: text)
        var runs: [[NSRange]] = []
        for picked in blocks {
            let line = text.lineRange(for: NSRange(location: picked.location, length: 0))
            guard BlockModel.whole(at: line, in: text, fences: fences) == nil, !holdsPage(picked, in: text) else { continue }
            let block = EditorSyntax.quote(text, line) ?? picked
            guard let last = runs.last?.last else { runs.append([block]); continue }
            if last == block { continue }
            let between = NSRange(location: NSMaxRange(last), length: max(0, block.location - NSMaxRange(last)))
            if BlockModel.isBlank(text.substring(with: between)) { runs[runs.count - 1].append(block) } else { runs.append([block]) }
        }
        return runs.map { callout(around: $0, in: text) }
    }

    /// One callout around `blocks`, kept apart from the lines Markdown would
    /// read as part of it: a quote above, a quote or a paragraph below.
    private static func callout(around blocks: [NSRange], in text: NSString) -> Edit {
        let range = blocks.reduce(blocks[0], NSUnionRange)
        var (lines, newline) = self.lines(of: range, in: text)
        if EditorSyntax.quote(text, blocks[0]) != nil, blocks.count == 1 {
            lines = lines.map { String($0.drop { $0 == " " || $0 == "\t" }) }
        } else {
            if blocks.count == 1 {
                let words = lines[0].drop { $0 == " " || $0 == "\t" }
                let marker = words.range(of: markerPattern, options: .regularExpression)
                lines = [String(words[(marker?.upperBound ?? words.startIndex)...])] + unindented(Array(lines.dropFirst()))
            } else {
                lines = unindented(lines)
            }
            lines = lines.map(quoted)
        }
        var out = "> [!NOTE]\n" + lines.joined(separator: "\n") + (newline ? "\n" : "")
        if range.location > 0, lineText(at: range.location - 1, in: text).hasPrefix(">") { out = "\n" + out }
        if NSMaxRange(range) < text.length {
            let below = lineText(at: NSMaxRange(range), in: text)
            if !BlockModel.isBlank(below), below.range(of: startsBlock, options: .regularExpression) == nil { out += "\n" }
        }
        return (range, out)
    }

    /// The edit that gives `block` the marker `prefix`: a callout opens back
    /// into its lines first (its title is one of them), any other block is
    /// `retyped` on its first line.
    static func turned(_ block: NSRange, into prefix: String, keepIndent: Bool, in text: NSString) -> Edit {
        let first = text.lineRange(for: NSRange(location: block.location, length: 0))
        guard let callout = EditorSyntax.callout(text, first) else { return retyped(first, prefix: prefix, keepIndent: keepIndent, in: text) }
        var (lines, newline) = self.lines(of: callout.block, in: text)
        lines = lines.map { $0.replacingOccurrences(of: #"^[ \t]*> ?"#, with: "", options: .regularExpression) }
        let title = lines.removeFirst().replacingOccurrences(of: #"^[ \t]*\[![^\]]*\][+-]?[ \t]*"#, with: "", options: .regularExpression)
        if !BlockModel.isBlank(title) || lines.isEmpty { lines.insert(title, at: 0) }
        if prefix == "> " {
            lines = lines.map(quoted)
        } else {
            let head = lines[0] as NSString
            let edit = retyped(NSRange(location: 0, length: head.length), prefix: prefix, keepIndent: keepIndent, in: head)
            lines[0] = head.replacingCharacters(in: edit.range, with: edit.replacement)
        }
        return (callout.block, lines.joined(separator: "\n") + (newline ? "\n" : ""))
    }

    /// What ends a callout above it without a blank line between.
    private static let startsBlock = #"^(#{1,6} |[-*+] |1\. |```)"#

    private static func quoted(_ line: String) -> String { BlockModel.isBlank(line) ? ">" : "> " + line }

    private static func lines(of range: NSRange, in text: NSString) -> (lines: [String], newline: Bool) {
        var lines = text.substring(with: range).components(separatedBy: "\n")
        let newline = lines.count > 1 && lines.last == ""
        if newline { lines.removeLast() }
        return (lines, newline)
    }

    private static func lineText(at location: Int, in text: NSString) -> String {
        text.substring(with: text.lineRange(for: NSRange(location: location, length: 0)))
    }

    /// `lines` moved left together until the shallowest is at the margin.
    private static func unindented(_ lines: [String]) -> [String] {
        let step = lines.filter { !BlockModel.isBlank($0) }.map { BlockModel.width(of: $0) }.min() ?? 0
        return lines.map { line in
            var gone = 0
            return String(line.drop { character in
                guard gone < step, character == " " || character == "\t" else { return false }
                gone += BlockModel.width(Substring(String(character)))
                return true
            })
        }
    }

    private static func holdsPage(_ block: NSRange, in text: NSString) -> Bool {
        lines(of: block, in: text).lines.contains { BlockIds.id(of: $0)?.hasPrefix("page-") == true }
    }
}
