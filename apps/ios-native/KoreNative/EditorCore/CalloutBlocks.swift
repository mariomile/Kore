import Foundation

/// Turn into: Callout and back, for iPhone and Mac. A callout is one block
/// (`BlockModel.whole`): what is inside it is quoted Markdown under the
/// `> [!NOTE]` line, so it stays a callout in Obsidian too.
extension BlockOps {
    /// The edits, in text order, that turn `blocks` (in text order) into
    /// callouts. Neighbours (`runs`) share one callout and stay as written
    /// inside it; a block on its own gives it its words, without its marker,
    /// and the lines under it.
    static func callouts(from blocks: [NSRange], in text: NSString, fences: [NSRange]? = nil) -> [Edit] {
        runs(of: blocks, in: text, fences: fences).map { callout(around: $0, in: text) }
    }

    /// `blocks` (in text order) as what goes around them takes them: those
    /// with nothing but blank lines between them together, a quote whole.
    /// Atoms, callouts and pages (whose lines are the page) stay out.
    static func runs(of blocks: [NSRange], in text: NSString, fences: [NSRange]? = nil) -> [[NSRange]] {
        let fences = fences ?? BlockModel.fences(in: text)
        var runs: [[NSRange]] = []
        for picked in blocks {
            let line = text.lineRange(for: NSRange(location: picked.location, length: 0))
            guard BlockModel.whole(at: line, in: text, fences: fences) == nil,
                  !lines(of: picked, in: text).lines.contains(where: { EmbedSyntax.pageId($0) != nil }) else { continue }
            let block = EditorSyntax.quote(text, line) ?? picked
            guard let last = runs.last?.last else { runs.append([block]); continue }
            if last == block { continue }
            let between = NSRange(location: NSMaxRange(last), length: max(0, block.location - NSMaxRange(last)))
            if BlockModel.isBlank(text.substring(with: between)) { runs[runs.count - 1].append(block) } else { runs.append([block]) }
        }
        return runs
    }

    /// One callout around `blocks`, at their depth (under a list item it
    /// stays in the item) and kept apart from the lines Markdown would read
    /// as part of it: a quote above, a quote or a paragraph below.
    private static func callout(around blocks: [NSRange], in text: NSString) -> Edit {
        let range = blocks.reduce(blocks[0], NSUnionRange)
        var (lines, newline) = self.lines(of: range, in: text)
        let depth = String(lines[0].prefix { $0 == " " || $0 == "\t" })
        if blocks.count == 1, EditorSyntax.quote(text, blocks[0]) != nil {
            lines = lines.map { String($0.drop { $0 == " " || $0 == "\t" }) }
        } else {
            if blocks.count == 1 {
                let words = lines[0].dropFirst(depth.count)
                let marker = words.range(of: markerPattern, options: .regularExpression)
                lines = [String(words[(marker?.upperBound ?? words.startIndex)...])] + unindented(Array(lines.dropFirst()))
            } else {
                lines = unindented(lines)
            }
            lines = lines.map(quoted)
        }
        var out = (["> [!NOTE]"] + lines).map { depth + $0 }.joined(separator: "\n") + (newline ? "\n" : "")
        if range.location > 0, EditorSyntax.quote(text, line(at: range.location - 1, in: text)) != nil { out = "\n" + out }
        if NSMaxRange(range) < text.length {
            let below = text.substring(with: line(at: NSMaxRange(range), in: text))
            if !BlockModel.isBlank(below), below.range(of: startsBlock, options: .regularExpression) == nil { out += "\n" }
        }
        return (range, out)
    }

    /// The edit that gives `block` the marker `prefix`: a page is one no more
    /// (`PageBlocks.unpaged`); a callout opens back
    /// into its lines (`opened`), its first words take the marker and, in a
    /// list, the lines after them go under it; any other block is `retyped`
    /// on its first line.
    static func turned(_ block: NSRange, into prefix: String, keepIndent: Bool, in text: NSString) -> Edit {
        let first = text.lineRange(for: NSRange(location: block.location, length: 0))
        if let page = PageBlocks.unpaged(first, into: prefix, keepIndent: keepIndent, in: text) { return page }
        guard let callout = opened(first, in: text) else { return retyped(first, prefix: prefix, keepIndent: keepIndent, in: text) }
        var lines = callout.lines
        if prefix == "> " {
            lines = lines.map(quoted)
        } else if lines[0].range(of: standsAlone, options: .regularExpression) == nil {
            let head = lines[0] as NSString
            let edit = retyped(NSRange(location: 0, length: head.length), prefix: prefix, in: head)
            // An item's words with its children under them, as before they went in.
            if BlockModel.isItem(prefix), !BlockModel.isItem(lines[0]) {
                lines = [lines[0]] + lines.dropFirst().map { BlockModel.isBlank($0) ? $0 : "\t" + $0 }
            }
            lines[0] = head.replacingCharacters(in: edit.range, with: edit.replacement)
        }
        if keepIndent { lines = lines.map { BlockModel.isBlank($0) ? $0 : callout.depth + $0 } }
        return (callout.block, lines.joined(separator: "\n") + (callout.newline ? "\n" : ""))
    }

    /// The callout holding `line` without its quote markers: its title, if it
    /// has one, then its lines from the first with words.
    static func opened(_ line: NSRange, in text: NSString) -> (block: NSRange, depth: String, lines: [String], newline: Bool)? {
        guard let block = EditorSyntax.callout(text, line)?.block else { return nil }
        var (lines, newline) = self.lines(of: block, in: text)
        let depth = String(lines[0].prefix { $0 == " " || $0 == "\t" })
        lines = lines.map { $0.replacingOccurrences(of: #"^[ \t]*> ?"#, with: "", options: .regularExpression) }
        lines[0] = lines[0].replacingOccurrences(of: #"^[ \t]*\[![^\]]*\][+-]?[ \t]*"#, with: "", options: .regularExpression)
        let words = lines.drop { BlockModel.isBlank($0) }
        return (block, depth, words.isEmpty ? [""] : Array(words), newline)
    }

    /// The first line of a code block, a table or a quote: a marker on it would break it.
    private static let standsAlone = #"^[ \t]*(```|\||>)"#

    private static func quoted(_ line: String) -> String { BlockModel.isBlank(line) ? ">" : "> " + line }

    private static func line(at location: Int, in text: NSString) -> NSRange { text.lineRange(for: NSRange(location: location, length: 0)) }

    /// `lines` moved left together until the shallowest is at the margin.
    static func unindented(_ lines: [String]) -> [String] {
        let step = lines.filter { !BlockModel.isBlank($0) }.map { BlockModel.width(of: $0) }.min() ?? 0
        return lines.map { line in
            var gone = 0
            let rest = line.drop { character in
                guard gone < step, character == " " || character == "\t" else { return false }
                gone += character == "\t" ? 4 : 1
                return true
            }
            // A tab wider than the step leaves the rest of it.
            return String(repeating: " ", count: max(0, gone - step)) + rest
        }
    }
}
