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

    /// The blank line that goes with `block` when it is taken out. Of the
    /// blank lines above and below it one was a break on each side; the
    /// blocks left need one break between them, and a note's first or last
    /// block none, so the other would show as an empty line.
    static func spare(around block: NSRange, in text: NSString) -> NSRange? {
        let above = blankLine(at: block.location - 1, in: text), below = blankLine(at: NSMaxRange(block), in: text)
        if let above { return below != nil || NSMaxRange(block) == text.length ? above : nil }
        // Only a note's first block may have lines right over it that aren't
        // text (its properties): nothing above to read for any other.
        guard let below else { return nil }
        return block.location <= BlockModel.frontmatter(text).map(NSMaxRange) ?? 0 ? below : nil
    }

    /// The line holding `location`, if it is a blank one.
    static func blankLine(at location: Int, in text: NSString) -> NSRange? {
        guard location >= 0, location < text.length else { return nil }
        let line = text.lineRange(for: NSRange(location: location, length: 0))
        return isBlank(text, line) ? line : nil
    }

    /// Where the caret goes after a block was taken out at `location`: a
    /// break there would show as an empty line, so to the block under it.
    static func caret(afterRemovalAt location: Int, in text: NSString) -> Int {
        let line = text.lineRange(for: NSRange(location: min(location, text.length), length: 0))
        return isBlank(text, line) && isBreak(line, in: text) ? NSMaxRange(line) : min(location, text.length)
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

    /// Where Return acts with the caret at `caret`: a caret in a link's
    /// closing syntax (between or before the `]]` of `[[X posts]]`, or in a
    /// link's `](url)`, hidden or muted, where a tap at a line's end can
    /// land) acts right after the link, or at the line's end when only
    /// spaces follow it, so Return never splits a link. In code and the
    /// properties, and anywhere else, `caret` itself.
    static func returnCaret(at caret: Int, in text: NSString) -> Int {
        guard caret > 0, caret < text.length else { return caret }
        var line = text.lineRange(for: NSRange(location: caret, length: 0))
        if NSMaxRange(line) > line.location, text.character(at: NSMaxRange(line) - 1) == 10 { line.length -= 1 }
        guard caret > line.location, caret < NSMaxRange(line) else { return caret }
        let raw = text.substring(with: line)
        let whole = NSRange(location: 0, length: line.length)
        for (regex, label) in links {
            for m in regex.matches(in: raw, range: whole) {
                let closes = line.location + NSMaxRange(m.range(at: label)), end = line.location + NSMaxRange(m.range)
                guard caret >= closes, caret < end else { continue }
                let protected = BlockModel.protectedRanges(text)
                if (protected.fences + [protected.frontmatter].compactMap { $0 }).contains(where: { NSLocationInRange(line.location, $0) }) { return caret }
                let rest = text.substring(with: NSRange(location: end, length: NSMaxRange(line) - end))
                return rest.allSatisfy { $0 == " " || $0 == "\t" } ? NSMaxRange(line) : end
            }
        }
        return caret
    }

    /// Whether the caret stands at the end of a finished wiki link's name,
    /// right before its `]]` (`[[X posts|]]`): Return there leaves the link
    /// as it is instead of picking a suggestion, when `named` says a note
    /// has exactly that name.
    static func caretEndsLinkName(at caret: Int, in text: NSString, named: (String) -> Bool) -> Bool {
        guard caret + 2 <= text.length, text.substring(with: NSRange(location: caret, length: 2)) == "]]" else { return false }
        let line = text.lineRange(for: NSRange(location: caret, length: 0))
        let before = text.substring(with: NSRange(location: line.location, length: caret - line.location))
        guard let open = before.range(of: "[[", options: .backwards) else { return false }
        let name = String(before[open.upperBound...])
        return !name.isEmpty && !name.contains("]") && named(name)
    }

    /// A wiki link and a Markdown link, each with the group whose end is
    /// where its closing syntax starts.
    private static let links: [(NSRegularExpression, Int)] = [
        (try! NSRegularExpression(pattern: #"\[\[([^\]\n]+)\]\]"#), 1),
        (try! NSRegularExpression(pattern: #"\[([^\]\n]*)\]\([^)\n]*\)"#), 1),
    ]
}
