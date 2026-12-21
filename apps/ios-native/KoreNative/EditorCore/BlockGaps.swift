import Foundation

/// The room between blocks, the one rule the iPhone and the Mac editors
/// share (Mario 2026-12-20: "Perché non posso mettere uno spazio tra questi
/// blocchi?").
///
/// Tauri's editor reads blank lines this way (Meowdown's collectBlocks and
/// appendGapParagraphs): between two blocks a run of K blank lines is one
/// block break plus K-1 empty lines that show and take the caret; blank
/// lines before the first block or after the last all show. The break is
/// drawn as the block gap alone. So one Return between two blocks writes
/// two blank lines, or the empty line it made would vanish once the caret
/// left it, and Return at the end of an X post's card starts the next item
/// under the card instead of a new line of the saved post.
///
/// Foundation only: text in, ranges and edits out.
enum BlockGaps {
    static func isBlank(_ text: NSString, _ line: NSRange) -> Bool {
        text.rangeOfCharacter(from: notBlank, options: [], range: line).location == NSNotFound
    }

    private static let notBlank = CharacterSet.whitespacesAndNewlines.inverted

    /// Whether the blank line `line` is its run's block break, drawn as the
    /// gap alone: the run's first line, when blocks stand above and below
    /// it. The caret's own line shows all the same (only the caret's old
    /// and new lines restyle as it moves, so the break never moves to
    /// another line of the run).
    static func isBreak(_ line: NSRange, in text: NSString) -> Bool {
        // Most blank lines are a run's only one: look up one line, then
        // down only as far as the run goes.
        guard hasBlock(before: line, in: text) else { return false }
        var bottom = NSMaxRange(line)
        while bottom < text.length {
            let next = text.lineRange(for: NSRange(location: bottom, length: 0))
            if !isBlank(text, next) { return true }
            bottom = NSMaxRange(next)
        }
        return false
    }

    /// Whether a plain Return at `caret` writes two newlines: at the end
    /// of a block with another right under it, or at the start of a block
    /// with another right above, one newline would leave the only blank
    /// line between them, the break, and the empty line Return made would
    /// vanish as the caret left it. Code and the properties keep one.
    static func returnWritesTwo(at caret: Int, in text: NSString) -> Bool {
        let line = BlockModel.line(at: caret, in: text)
        guard line.length > 0, !isBlank(text, line) else { return false }
        let protected = BlockModel.protectedRanges(text)
        let end = NSMaxRange(line) - (text.character(at: NSMaxRange(line) - 1) == 10 ? 1 : 0)
        // The end of a fence's last line is the end of its block.
        if protected.fences.contains(where: { NSLocationInRange(line.location, $0) && !(caret == end && NSMaxRange($0) == NSMaxRange(line)) })
            || protected.frontmatter.map({ NSLocationInRange(line.location, $0) }) == true { return false }
        if caret == end { return hasBlock(after: line, in: text) }
        if caret == line.location { return hasBlock(before: line, in: text) }
        return false
    }

    /// Whether emptying `line` (Return on an empty item or quote line) makes
    /// it the only blank line between two blocks: then it takes a second
    /// newline, so the empty line stays.
    static func emptyingLeavesBreak(_ line: NSRange, in text: NSString) -> Bool {
        hasBlock(before: line, in: text) && hasBlock(after: line, in: text)
    }

    private static func hasBlock(before line: NSRange, in text: NSString) -> Bool {
        line.location > 0 && !isBlank(text, text.lineRange(for: NSRange(location: line.location - 1, length: 0)))
    }

    private static func hasBlock(after line: NSRange, in text: NSString) -> Bool {
        NSMaxRange(line) < text.length && !isBlank(text, text.lineRange(for: NSRange(location: NSMaxRange(line), length: 0)))
    }

    /// What Return writes with the caret at the very end of an X post's
    /// card: the next item, under the card at the card's own level (a saved
    /// post takes no new quote line). Nil anywhere else.
    static func returnLeavingCard(at caret: Int, in text: NSString) -> String? {
        guard caret > 0, caret <= text.length else { return nil }
        let line = text.lineRange(for: NSRange(location: caret - 1, length: 0))
        guard let card = EditorSyntax.xCard(text, line), card.last else { return nil }
        let end = NSMaxRange(card.item)
        let contentEnd = end > card.item.location && text.character(at: end - 1) == 10 ? end - 1 : end
        guard caret == contentEnd else { return nil }
        let byline = text.substring(with: text.lineRange(for: NSRange(location: card.item.location, length: 0)))
        guard let marker = byline.range(of: #"^[ \t]*[-*+] "#, options: .regularExpression) else { return nil }
        // A folded card's `+` is its own: the new item starts open.
        return "\n" + byline[marker].replacingOccurrences(of: "+", with: "-")
    }

    /// Where Return acts with the caret at `caret`: a caret in the closing
    /// syntax of a link that ends its line (between the `]]` of
    /// `[[X posts]]`, or in a link's `](url)`, hidden or muted, where a tap
    /// at the line's end can land) acts at the line's end, so Return never
    /// splits the link. Anywhere else, code and the properties included,
    /// `caret` itself.
    static func returnCaret(at caret: Int, in text: NSString) -> Int {
        guard caret > 0, caret < text.length else { return caret }
        var line = text.lineRange(for: NSRange(location: caret, length: 0))
        if NSMaxRange(line) > line.location, text.character(at: NSMaxRange(line) - 1) == 10 { line.length -= 1 }
        guard caret > line.location, caret < NSMaxRange(line) else { return caret }
        let raw = text.substring(with: line) as NSString
        for (regex, label) in closingLinks {
            guard let m = regex.firstMatch(in: raw as String, range: NSRange(location: 0, length: raw.length)) else { continue }
            if caret >= line.location + NSMaxRange(m.range(at: label)), caret < line.location + NSMaxRange(m.range) {
                let protected = BlockModel.protectedRanges(text)
                let verbatim = (protected.fences + [protected.frontmatter].compactMap { $0 }).contains { NSLocationInRange(line.location, $0) }
                return verbatim ? caret : NSMaxRange(line)
            }
        }
        return caret
    }

    /// A wiki link and a Markdown link that end their line, each with the
    /// group whose end is where its closing syntax starts.
    private static let closingLinks: [(NSRegularExpression, Int)] = [
        (try! NSRegularExpression(pattern: #"\[\[([^\]\n]+)\]\]\s*$"#), 1),
        (try! NSRegularExpression(pattern: #"\[([^\]\n]*)\]\([^)\n]*\)\s*$"#), 1),
    ]
}
