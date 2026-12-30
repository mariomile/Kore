import Foundation

/// The room between blocks, the one rule the iPhone and the Mac editors
/// share (Mario 2026-12-20: "Perché non posso mettere uno spazio tra questi
/// blocchi?").
///
/// Two rules, and the page never moves under the caret:
/// - the first blank line under a block is the block break, drawn as the
///   block gap alone; every other blank line is an empty line that shows and
///   takes the caret, so K blank lines between two blocks are one break and
///   K-1 empty lines, as in Tauri (Meowdown's appendGapParagraphs);
/// - a key that would make or unmake a break also writes or takes the newline
///   that keeps every other line where it is (`returning`, `emptying`,
///   `change`): the caret goes one line down with Return, one up with
///   Backspace on an empty line, and stays put for a letter typed or deleted.
///   Words typed under a list or a quote, or above words or a divider, get
///   their break too, or Markdown makes one block of the two.
///   `BlockGapStepsTests` holds this for random keys.
///
/// Foundation only: text in, ranges and edits out.
enum BlockGaps {
    typealias Edit = PostBlock.Edit

    static func isBlank(_ text: NSString, _ line: NSRange) -> Bool {
        text.rangeOfCharacter(from: notBlank, options: [], range: line).location == NSNotFound
    }

    private static let notBlank = CharacterSet.whitespacesAndNewlines.inverted

    /// Whether the blank line `line` is a block break: right under a block,
    /// with a line after it (the empty last line of a note counts, so a
    /// letter typed there changes nothing above it). The caret's own line
    /// shows all the same.
    static func isBreak(_ line: NSRange, in text: NSString) -> Bool {
        hasBlock(before: line, in: text) && endsWithNewline(line, in: text)
    }

    // MARK: What the keys write

    /// A plain Return at `caret`: a line further down, whose empty line stays
    /// once the caret leaves it. Next to a block that takes two newlines, or
    /// one and the break already there. Code, the properties and a line cut
    /// in two keep one. `lead` is what the new line starts with, in an item.
    static func returning(at caret: Int, in text: NSString, lead: String = "") -> Edit {
        let line = text.lineRange(for: NSRange(location: caret, length: 0))
        let end = contentEnd(of: line, in: text)
        // Spaces after the caret are no words.
        let atEnd = isBlank(text, NSRange(location: caret, length: end - caret))
        let insert = { (newlines: String) in
            Edit(range: NSRange(location: caret, length: 0), text: newlines + lead, caret: caret + ((newlines + lead) as NSString).length)
        }
        guard !isLiteral(line, in: text, endingAt: atEnd && !isBlank(text, line)) else { return insert("\n") }
        if isBlank(text, line) || caret == line.location {
            return hasBlock(before: line, in: text) ? insert("\n\n") : insert("\n")
        }
        guard atEnd else { return insert("\n") }
        switch below(line, in: text) {
        case .block: return insert("\n\n")
        case .blank:
            // On the empty line under the new break.
            let rest = NSRange(location: caret, length: lead.isEmpty ? 0 : NSMaxRange(line) - caret)
            let written = "\n" + text.substring(with: rest) + lead
            return Edit(range: rest, text: written, caret: NSMaxRange(line) + 1 + (lead as NSString).length)
        case .end: return insert("\n")
        }
    }

    /// The deletion of `range`, inside one line, that may leave it empty: its
    /// last letter, or the `marker` of an item, a quote or a heading. The
    /// empty line stays a line of its own and the lines under it stay put.
    /// Without a marker, words typed at the note's end are no longer more of
    /// the item or the quote above.
    static func emptying(_ range: NSRange, marker: Bool, in text: NSString) -> Edit {
        let plain = Edit(range: range, text: "", caret: range.location)
        let line = text.lineRange(for: range), end = contentEnd(of: line, in: text)
        guard isBlank(text, NSRange(location: line.location, length: range.location - line.location)),
              isBlank(text, NSRange(location: NSMaxRange(range), length: max(0, end - NSMaxRange(range)))) else { return plain }
        let under = below(line, in: text), over = hasBlock(before: line, in: text)
        let needsBreak = over && (under == .block || marker)
        guard under == .blank || needsBreak, !isLiteral(line, in: text) else { return plain }
        guard under == .blank else { return Edit(range: range, text: "\n", caret: range.location + 1) }
        // The break under the line shows from now on: the line takes its place.
        if over { return Edit(range: range, text: "", caret: NSMaxRange(line) - range.length) }
        return Edit(range: NSRange(location: range.location, length: NSMaxRange(line) - range.location), text: "", caret: range.location)
    }

    /// What typing `typed` over `range` writes instead, with `selection` as it
    /// stands, so that the lines around it stay put; nil when the key as it is
    /// already does. Return has its own rule (`returning`).
    static func change(_ range: NSRange, typing typed: String, selection: NSRange, in text: NSString) -> Edit? {
        if let mark = fencing(range, typed, in: text) ?? dividing(range, typed, in: text) { return mark }
        if typed.isEmpty {
            guard range.length > 0 else { return nil }
            if text.rangeOfCharacter(from: .newlines, options: [], range: range).location != NSNotFound {
                let isBackspace = range.length == 1 && selection == NSRange(location: NSMaxRange(range), length: 0)
                return isBackspace ? backspace(at: selection.location, in: text) : nil
            }
            let edit = emptying(range, marker: false, in: text)
            return edit.range == range && edit.text.isEmpty && edit.caret == range.location ? nil : edit
        }
        guard range.length == 0 else { return nil }
        if typed == " " { return startingItem(at: range.location, in: text) }
        guard typed.rangeOfCharacter(from: notBlank) != nil else { return nil }
        // The first letter of an empty line makes a block: the empty line
        // under it would become its break, and the block above could take it
        // in, or it the line under it.
        let line = text.lineRange(for: range)
        guard isBlank(text, line) else { return nil }
        let over = line.length <= 1 && isTakenIn(typed, under: line, in: text) ? "\n" : ""
        let under = room(under: line, for: typed, in: text)
        guard !over.isEmpty || !under.isEmpty, !isLiteral(line, in: text) else { return nil }
        let rest = NSRange(location: range.location, length: contentEnd(of: line, in: text) - range.location)
        return Edit(range: rest, text: over + typed + text.substring(with: rest) + under, caret: range.location + ((over + typed) as NSString).length)
    }

    /// The newline that goes under `typed`, written on the empty `line`: a
    /// break of its own, so an empty line under it stays one and a block there
    /// is not joined.
    static func room(under line: NSRange, for typed: String, in text: NSString) -> String {
        // Whole lines leave the empty line they were written on under them.
        guard !opensFence(typed), !typed.hasSuffix("\n") else { return "" }
        return switch below(line, in: text) {
        case .blank: "\n"
        case .block: takesIn(NSMaxRange(line), in: text) ? "\n" : ""
        case .end: ""
        }
    }

    /// Whether `typed`, on an empty line, opens a code block: the lines under
    /// it are its code, where a break would show as one more line.
    private static func opensFence(_ typed: String) -> Bool {
        BlockModel.fenceMark(typed) != nil && !typed.contains("\n")
    }

    /// The third mark of a code block's opening line, typed or taken back at
    /// its end. The first mark was words still, with a break under them: the
    /// block takes it out, as in code it would show, and gives it back.
    private static func fencing(_ range: NSRange, _ typed: String, in text: NSString) -> Edit? {
        let mark = typed.isEmpty && range.length == 1 ? text.substring(with: range) : range.length == 0 ? typed : ""
        guard mark == "`" || mark == "~" else { return nil }
        let line = text.lineRange(for: range), end = contentEnd(of: line, in: text)
        guard NSMaxRange(range) == end else { return nil }
        let left = text.substring(with: NSRange(location: line.location, length: range.location - line.location))
        let under = below(line, in: text)
        guard under != .end, left.trimmingCharacters(in: .whitespaces) + mark == String(repeating: mark, count: 3) else { return nil }
        guard typed.isEmpty else {
            guard under == .blank, !isLiteral(line, in: text) else { return nil }
            return Edit(range: NSRange(location: end, length: 1), text: typed, caret: end + 1)
        }
        guard under == .blank || takesIn(NSMaxRange(line), in: text) else { return nil }
        // A closing line's break was never taken.
        let protected = BlockModel.protectedRanges(text)
        guard !protected.fences.contains(where: { $0.location != line.location && NSLocationInRange(line.location, $0) }),
              protected.frontmatter.map({ NSLocationInRange(line.location, $0) }) != true else { return nil }
        return Edit(range: range, text: "\n", caret: range.location)
    }

    /// The third dash of a divider typed right under words, which Markdown
    /// would make a heading: a break goes between.
    private static func dividing(_ range: NSRange, _ typed: String, in text: NSString) -> Edit? {
        guard typed == "-", range.length == 0 else { return nil }
        let line = text.lineRange(for: range)
        guard line.location > 0, contentEnd(of: line, in: text) == range.location else { return nil }
        let dashes = NSRange(location: line.location, length: range.location - line.location)
        guard text.substring(with: dashes).trimmingCharacters(in: .whitespaces) == "--" else { return nil }
        let above = text.lineRange(for: NSRange(location: line.location - 1, length: 0)), words = text.substring(with: above)
        guard !isBlank(text, above), words.range(of: BlockOps.markerPattern, options: .regularExpression) == nil,
              !EditorSyntax.isRule(words.trimmingCharacters(in: .whitespacesAndNewlines)), BlockModel.atom(at: above, in: text) == nil,
              !isLiteral(line, in: text), !closesProperties(line, in: text) else { return nil }
        return Edit(range: dashes, text: "\n" + text.substring(with: dashes) + typed, caret: range.location + 2)
    }

    /// Whether a `---` on `line` would close the properties the note opens with.
    private static func closesProperties(_ line: NSRange, in text: NSString) -> Bool {
        let first = text.lineRange(for: NSRange(location: 0, length: 0))
        return text.substring(with: first).trimmingCharacters(in: .whitespacesAndNewlines) == "---" && BlockModel.frontmatter(text) == nil
    }

    /// Whether `typed`, on the empty `line`, would be more of the item, the
    /// quote or the table above: Markdown runs an item and a quote on through
    /// the plain lines right under them, a table through the next one. A block
    /// break keeps the words a paragraph of their own.
    private static func isTakenIn(_ typed: String, under line: NSRange, in text: NSString) -> Bool {
        guard typed.range(of: BlockOps.markerPattern, options: .regularExpression) == nil else { return false }
        if line.location > 0, !typed.hasPrefix("|"),
           EditorSyntax.table(text, text.lineRange(for: NSRange(location: line.location - 1, length: 0))) != nil { return true }
        var start = line.location
        for _ in 0..<lazyReach where start > 0 {
            let above = text.lineRange(for: NSRange(location: start - 1, length: 0))
            let raw = text.substring(with: above)
            // A title ends with its line, an item's own included.
            if BlockModel.isItem(raw) { return NoteLine.heading(on: above, in: text) == nil }
            if raw.drop(while: { $0 == " " }).hasPrefix(">") { return true }
            guard !isBlank(text, above), isWords(above, in: text) else { return false }
            start = above.location
        }
        return false
    }

    /// Whether the block `below`, set right under `above`, would be read as
    /// more of it. What starts with an indent is there to be.
    static func runsOn(_ below: String, under above: String) -> Bool {
        let head = below.prefix { !$0.isNewline }, above = above as NSString
        guard let first = head.first, first != " ", first != "\t", BlockModel.fenceMark(below) == nil, !EditorSyntax.isRule(String(head)) else { return false }
        return isTakenIn(below, under: NSRange(location: above.length, length: 0), in: above)
    }

    /// Whether the block `below`, set right under `above`, would be one with it
    /// for Markdown: words run on under words, an item or a table, and two
    /// quotes or two tables are one. (`runsOn` is Kore's own reading, where
    /// each line of words, and of a quote, is a block already.)
    static func joins(_ below: String, to above: String) -> Bool {
        let over = String(above[(above.dropLast().lastIndex { $0.isNewline }.map(above.index(after:)) ?? above.startIndex)...])
        let under = String(below.prefix { !$0.isNewline })
        let words = over.trimmingCharacters(in: .whitespacesAndNewlines), next = under.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty, !next.isEmpty else { return false }
        if words.hasPrefix(">"), next.hasPrefix(">") { return true }
        // An item goes on a list, or ends the text of the one above.
        if BlockModel.isItem(under), BlockModel.isItem(over) || BlockModel.width(of: over) > BlockModel.width(of: under) { return false }
        return !startsItsOwn(next) && !BlockModel.isHeading(words) && !EditorSyntax.isRule(words) && BlockModel.fenceMark(words) == nil
    }

    /// `lines` as they go in place of `block`, whole lines of `text`: a blank
    /// line keeps them apart from a neighbour they would be one with.
    static func apart(_ lines: [String], inPlaceOf block: NSRange, in text: NSString) -> String {
        let line = { (at: Int) in text.substring(with: text.lineRange(for: NSRange(location: at, length: 0))) }
        let body = BlockModel.frontmatter(text).map(NSMaxRange) ?? 0, end = NSMaxRange(block)
        var written = lines.joined(separator: "\n")
        if end < text.length, joins(line(end), to: written) { written += "\n" }
        if block.location > body, joins(written, to: line(block.location - 1)) { written = "\n" + written }
        return written + (end > block.location && text.character(at: end - 1) == 10 ? "\n" : "")
    }

    /// Whether words right above the line at `next` would run on into it.
    private static func takesIn(_ next: Int, in text: NSString) -> Bool {
        !startsItsOwn(text.substring(with: text.lineRange(for: NSRange(location: next, length: 0))).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Whether `line` starts a block of its own right under words: Markdown
    /// makes a heading of a row of dashes, more words of a number but 1.
    private static func startsItsOwn(_ line: String) -> Bool { line.range(of: ownBlock, options: .regularExpression) != nil }

    private static let ownBlock = #"^(?:#{1,6}[ \t]|>|```|~~~|(?:[-*+]|1[.)])[ \t]+\S|([*_])(?:[ \t]*\1){2,}$)"#

    /// How many plain lines down an item still counts as theirs, as the
    /// editors draw it (`MarkdownStyler.lazyItem`).
    private static let lazyReach = 30

    /// The space that makes an item of what the line starts with (`-`, `1.`,
    /// `[]`), right under the break of another item: the list goes on, with no
    /// break in it.
    private static func startingItem(at caret: Int, in text: NSString) -> Edit? {
        let line = text.lineRange(for: NSRange(location: caret, length: 0))
        let typed = NSRange(location: line.location, length: caret - line.location)
        let marker = text.substring(with: typed) + " "
        guard typed.length <= 10, BlockModel.isItem(TypingRules.afterSpace(marker, joinsDashes: false)?.replacement ?? marker),
              breakUnderItem(over: line, in: text) != nil else { return nil }
        return joining(typed, to: marker, in: text)
    }

    /// `marker` (a line's indent and `- `, `1. `, `## `) in place of `old`, the
    /// one its line starts with. An item right under the break of another
    /// takes the break out: the list goes on.
    static func marking(_ old: NSRange, with marker: String, in text: NSString) -> Edit {
        BlockModel.isItem(marker) ? joining(old, to: marker, in: text) : Edit(range: old, text: marker, caret: old.location + (marker as NSString).length)
    }

    /// `marking` by a button or a shortcut, the caret at `caret`. On an empty
    /// line it is the line's first letter: the lines under it keep their place
    /// and stay apart. Taken back, it leaves the empty line.
    static func retyping(_ old: NSRange, with marker: String, caret: Int, in text: NSString) -> Edit {
        let edit = marking(old, with: marker, in: text)
        let line = text.lineRange(for: NSRange(location: old.location, length: 0))
        let rest = NSRange(location: NSMaxRange(old), length: max(0, contentEnd(of: line, in: text) - NSMaxRange(old)))
        guard isBlank(text, rest), !isLiteral(line, in: text) else {
            return Edit(range: edit.range, text: edit.text, caret: max(edit.caret, caret + (edit.text as NSString).length - edit.range.length))
        }
        if marker.isEmpty { return old.length > 0 ? emptying(old, marker: true, in: text) : edit }
        // A heading takes in nothing.
        guard isBlank(text, line), !(marker.hasPrefix("#") && below(line, in: text) == .block) else { return edit }
        let under = room(under: line, for: marker, in: text)
        guard !under.isEmpty else { return edit }
        return Edit(range: NSUnionRange(edit.range, rest), text: edit.text + text.substring(with: rest) + under, caret: edit.caret)
    }

    private static func joining(_ old: NSRange, to marker: String, in text: NSString) -> Edit {
        let line = text.lineRange(for: NSRange(location: old.location, length: 0))
        let start = breakUnderItem(over: line, in: text)?.location ?? old.location
        return Edit(range: NSRange(location: start, length: NSMaxRange(old) - start), text: marker, caret: start + (marker as NSString).length)
    }

    /// The number an item on `line` takes: one more than the item it goes on
    /// from, over that one's text or one blank line, else 1.
    static func nextNumber(on line: NSRange, in text: NSString) -> Int {
        let width = BlockModel.width(ofLine: line, in: text) ?? line.length
        var start = line.location, blanks = 0
        while start > 0 {
            let above = text.lineRange(for: NSRange(location: start - 1, length: 0))
            start = above.location
            guard let inset = BlockModel.width(ofLine: above, in: text) else {
                blanks += 1
                if blanks > 1 { return 1 }
                continue
            }
            blanks = 0
            guard inset <= width else { continue }
            let words = text.substring(with: above)
            guard inset == width, let number = words.range(of: #"^\s*\d+(?=\. )"#, options: .regularExpression) else { return 1 }
            return (Int(words[number].trimmingCharacters(in: .whitespaces)) ?? 0) + 1
        }
        return 1
    }

    /// The block break right over `line`, when an item stands over it.
    private static func breakUnderItem(over line: NSRange, in text: NSString) -> NSRange? {
        guard line.location > 0 else { return nil }
        let above = text.lineRange(for: NSRange(location: line.location - 1, length: 0))
        guard above.location > 0, isBlank(text, above), isBreak(above, in: text), !isLiteral(line, in: text),
              BlockModel.isItem(text.substring(with: text.lineRange(for: NSRange(location: above.location - 1, length: 0)))) else { return nil }
        return above
    }

    /// Backspace at a line's start next to a break, which is not drawn: up to
    /// the end of the block above in one key. The break stays while a line
    /// follows, as before the empty line was made, but not between two items.
    private static func backspace(at caret: Int, in text: NSString) -> Edit? {
        let line = text.lineRange(for: NSRange(location: caret, length: 0))
        let above = text.lineRange(for: NSRange(location: caret - 1, length: 0))
        guard caret == line.location, !isLiteral(line, in: text) else { return nil }
        let under = below(line, in: text), empty = isBlank(text, line)
        if !isBlank(text, above) {
            // The caret on the break itself, which shows until the caret leaves.
            guard empty, under == .blank || under == .block && !areItems(above, NSMaxRange(line), in: text) else { return nil }
            return Edit(range: NSRange(location: caret, length: 0), text: "", caret: caret - 1)
        }
        guard isBreak(above, in: text), empty || isWords(line, in: text) else { return nil }
        // Code, a table or a post never takes words at its end.
        let end = above.location - 1, block = text.lineRange(for: NSRange(location: end, length: 0))
        guard BlockModel.atom(at: block, in: text) == nil, !isLiteral(block, in: text) else { return nil }
        let keeps = empty && endsWithNewline(line, in: text) && !(under == .block && areItems(block, NSMaxRange(line), in: text))
        let start = keeps ? above.location : end
        return Edit(range: NSRange(location: start, length: caret - start), text: "", caret: end)
    }

    /// Whether `line` is plain words: a marker, a divider, a table, code or a
    /// picture joined to the words above would be broken.
    static func isWords(_ line: NSRange, in text: NSString, fences: [NSRange]? = nil) -> Bool {
        let content = ImageAtoms.content(of: line, in: text)
        let raw = text.substring(with: content).trimmingCharacters(in: .whitespaces)
        return raw.range(of: BlockOps.markerPattern, options: .regularExpression) == nil && !EditorSyntax.isRule(raw)
            && ImageAtoms.pictureLine(content, in: text) == nil && BlockModel.atom(at: line, in: text, fences: fences) == nil
    }

    /// Whether `line` and the line at `next` are both list items.
    private static func areItems(_ line: NSRange, _ next: Int, in text: NSString) -> Bool {
        [line, text.lineRange(for: NSRange(location: next, length: 0))].allSatisfy {
            BlockModel.isItem(text.substring(with: $0))
        }
    }

    // MARK: Written over whole lines

    /// The break words need over them in place of the block on `line`, which
    /// kept itself apart from an item, a quote or a table right above it.
    static func breakOver(_ typed: String, inPlaceOf line: NSRange, in text: NSString) -> String {
        !isWords(line, in: text) && BlockModel.fenceMark(typed) == nil && isTakenIn(typed, under: line, in: text) ? "\n" : ""
    }

    /// The break `typed` needs under it in place of the block that ends with
    /// `last`, when that one took nothing in, `typed` does and the line under
    /// it runs on.
    static func breakUnder(_ typed: String, inPlaceOf last: NoteLine, in text: NSString) -> String {
        let note = typed as NSString, end = NoteLine(at: note.length, in: note)
        guard end.heading == nil, !EditorSyntax.isRule(note.substring(with: end.range)),
              !BlockModel.fences(in: note).contains(where: { BlockModel.holds($0, end.range, in: note) }) else { return "" }
        return last.item == nil && !isWords(last.range, in: text) && below(last.range, in: text) == .block && takesIn(NSMaxRange(last.range), in: text) ? "\n" : ""
    }

    // MARK: Blocks taken out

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

    // MARK: The lines around

    private enum Below { case blank, block, end }

    /// What stands right under `line`: an empty line that has a line after
    /// it, a block, or nothing but the note's empty last line.
    private static func below(_ line: NSRange, in text: NSString) -> Below {
        guard endsWithNewline(line, in: text), NSMaxRange(line) < text.length else { return .end }
        let next = text.lineRange(for: NSRange(location: NSMaxRange(line), length: 0))
        guard isBlank(text, next) else { return .block }
        return endsWithNewline(next, in: text) ? .blank : .end
    }

    private static func hasBlock(before line: NSRange, in text: NSString) -> Bool {
        line.location > 0 && !isBlank(text, text.lineRange(for: NSRange(location: line.location - 1, length: 0)))
    }

    private static func endsWithNewline(_ line: NSRange, in text: NSString) -> Bool {
        line.length > 0 && text.character(at: NSMaxRange(line) - 1) == 10
    }

    private static func contentEnd(of line: NSRange, in text: NSString) -> Int {
        NSMaxRange(line) - (endsWithNewline(line, in: text) ? 1 : 0)
    }

    /// Whether `line` is code or a property, where a newline is only a
    /// newline. `endingAt` says the caret stands at the line's end: the end
    /// of a fence's last line is the end of its block.
    private static func isLiteral(_ line: NSRange, in text: NSString, endingAt atEnd: Bool = false) -> Bool {
        let protected = BlockModel.protectedRanges(text)
        if let properties = protected.frontmatter, NSLocationInRange(line.location, properties) { return true }
        return protected.fences.contains { fence in
            BlockModel.holds(fence, line, in: text) && !(atEnd && NSMaxRange(fence) == NSMaxRange(line))
        }
    }

    // MARK: Cards and links

    /// What Return writes with the caret at the very end of an X post's
    /// card: the next item, under the card at the card's own level (a saved
    /// post takes no new quote line). Nil anywhere else.
    static func returnLeavingCard(at caret: Int, in text: NSString) -> String? {
        guard caret > 0, caret <= text.length else { return nil }
        let line = text.lineRange(for: NSRange(location: caret - 1, length: 0))
        guard let card = EditorSyntax.xCard(text, line), card.last else { return nil }
        guard caret == contentEnd(of: card.item, in: text) else { return nil }
        let byline = text.substring(with: text.lineRange(for: NSRange(location: card.item.location, length: 0)))
        guard let marker = byline.range(of: #"^[ \t]*[-*+] "#, options: .regularExpression) else { return nil }
        // A folded card's `+` is its own: the new item starts open.
        return "\n" + byline[marker].replacingOccurrences(of: "+", with: "-")
    }

    /// The line under the one holding `line`, past the break between two
    /// blocks; nil at the note's end.
    static func nextLine(under line: NSRange, in text: NSString) -> NSRange? {
        var next = NSMaxRange(text.lineRange(for: line))
        guard next < text.length else { return nil }
        let under = text.lineRange(for: NSRange(location: next, length: 0))
        guard isBlank(text, under), isBreak(under, in: text) else { return under }
        next = NSMaxRange(under)
        return next < text.length ? text.lineRange(for: NSRange(location: next, length: 0)) : nil
    }

    /// The line over the one holding `line`, past the break between two
    /// blocks; nil at the note's start.
    static func previousLine(over line: NSRange, in text: NSString) -> NSRange? {
        let start = text.lineRange(for: line).location
        guard start > 0 else { return nil }
        let above = text.lineRange(for: NSRange(location: start - 1, length: 0))
        guard isBlank(text, above), isBreak(above, in: text) else { return above }
        return above.location > 0 ? text.lineRange(for: NSRange(location: above.location - 1, length: 0)) : nil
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
        line.length = contentEnd(of: line, in: text) - line.location
        guard caret > line.location, caret < NSMaxRange(line) else { return caret }
        let raw = text.substring(with: line)
        let whole = NSRange(location: 0, length: line.length)
        for (regex, label) in links {
            for m in regex.matches(in: raw, range: whole) {
                let closes = line.location + NSMaxRange(m.range(at: label)), end = line.location + NSMaxRange(m.range)
                guard caret >= closes, caret < end else { continue }
                if isLiteral(line, in: text) { return caret }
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
