import Foundation

/// What a key does to the pages of a note that stand among its other lines.
/// Nobody loses what is out of sight: at the caret no line is joined to a
/// page's title or to what it hides, and over a part of a page a key takes the
/// words picked and leaves the rest of it.
///
/// Foundation only, no view or layout calls: text in, edits out.
extension NoteKeys {
    /// What `key` does on `page`, a note with the pages of `open` open in it;
    /// nil when it is the text view's own.
    static func press(_ key: Key, on page: Page, open: PageBlocks.Open) -> Outcome? {
        switch key {
        case .delete, .type, .enter, .lineBreak: break
        case .tab, .backtab, .numbered, .pick: return pressPlainly(key, on: page, open: open)
        }
        if let edit = PartsOfPages(page, open: open).spared() { return press(key, on: page, open: open, sparing: edit) }
        let done = pressPlainly(key, on: page, open: open)
        guard case .delete(let range) = key, page.selection.length == 0 else { return done }
        return PartsOfPages(page, open: open).kept(by: done ?? Outcome(edits: [Edit(range: range, text: "", caret: range.location)],
                                                                       selection: NSRange(location: range.location, length: 0))) ?? done
    }

    /// The key at the caret that is left once `edit` took what was selected.
    private static func press(_ key: Key, on page: Page, open: PageBlocks.Open, sparing edit: Edit) -> Outcome? {
        var page = page, open = open
        page.text = page.text.replacingCharacters(in: edit.range, with: edit.text) as NSString
        page.selection = NSRange(location: edit.caret, length: 0)
        page.substitution = nil
        open.zoom?.length += (edit.text as NSString).length - edit.range.length
        let end = edit.range.location + (edit.text as NSString).length
        let numbers = BlockOps.renumbered(around: [edit.range.location, end], after: .written, in: page.text)
        let left = Outcome(edits: [edit], selection: page.selection)
        guard case .delete = key else {
            guard var next = press(key, on: page, open: open) ?? written(key, on: page) else { return nil }
            next.edits.insert(edit, at: 0)
            return next
        }
        return left.counting(numbers.map { Edit(range: $0.range, text: $0.number, caret: $0.range.location) }, in: page.text)
    }

    /// What the text view would write by itself.
    private static func written(_ key: Key, on page: Page) -> Outcome? {
        guard case .type(let words) = key else { return nil }
        let pasted = ZoomedItem.pasted(words, over: page.selection, in: page.text).map { Edit(range: $0.range, text: $0.replacement, caret: $0.caret) }
        let edit = pasted ?? Edit(range: page.selection, text: words, caret: page.selection.location + (words as NSString).length)
        return Outcome(edits: [edit], selection: NSRange(location: edit.caret, length: 0))
    }
}

/// The pages of a note as a key finds them: each its card, all of it while it
/// is closed, its title's line while it is open.
private struct PartsOfPages {
    private let text: NSString
    private let selection: NSRange
    private let cards: () -> [PageBlocks.Page]

    init(_ page: NoteKeys.Page, open: PageBlocks.Open) {
        let text = page.text, caret = page.selection.location
        (self.text, selection) = (text, page.selection)
        cards = {
            PageBlocks.cards(PageBlocks.all(in: text), open: open).map { card in
                // With the caret in the lines it hides, they are all on show.
                var card = card
                card.isOpen = card.isOpen || NSLocationInRange(caret, card.body)
                return card
            }
        }
    }

    // MARK: At the caret

    /// `done`, a delete at the caret, unless it joins a line to a page: then
    /// it does nothing. Nil when it touches none. A caret it leaves out of
    /// sight goes to the end of the title.
    func kept(by done: NoteKeys.Outcome) -> NoteKeys.Outcome? {
        var left = text, newlines = 0
        for edit in done.edits {
            newlines += Self.newlines(in: left.substring(with: edit.range)) - Self.newlines(in: edit.text)
            left = left.replacingCharacters(in: edit.range, with: edit.text) as NSString
        }
        guard newlines > 0, case let cards = cards(), !cards.isEmpty else { return nil }
        let after = Dictionary(PageBlocks.all(in: left).map { ($0.id, $0) }) { first, _ in first }
        var done = done
        for card in cards {
            guard var now = after[card.id] else { return .init(edits: [], selection: selection) }
            now.isOpen = card.isOpen
            let shown = ImageAtoms.content(of: now.card, in: left)
            guard left.substring(with: shown) == text.substring(with: ImageAtoms.content(of: card.card, in: text)) else {
                return .init(edits: [], selection: selection)
            }
            let end = Self.title(of: now, in: left).end
            if done.selection.location > end, done.selection.location <= NSMaxRange(shown) { done.selection = NSRange(location: end, length: 0) }
        }
        return done
    }

    private static func newlines(in words: String) -> Int { words.utf16.reduce(0) { $0 + ($1 == 10 ? 1 : 0) } }

    // MARK: Over a selection

    /// What a key over the selection first takes out when it holds a part of a
    /// page and no more: the words picked, without the page's marker, its id
    /// and the lines it hides. Nil when it holds no such part.
    func spared() -> NoteKeys.Edit? {
        guard selection.length > 0, case let parts = cards().filter(isPartlyIn), let first = parts.first, let last = parts.last else { return nil }
        let end = NSMaxRange(selection)
        var kept = "", caret = selection.location
        for part in parts {
            let title = Self.title(of: part, in: text)
            if part.line.location > selection.location, !kept.hasSuffix("\n") { kept += "\n" }
            kept += piece(from: part.line.location, to: title.start)
            kept += piece(from: title.end, to: NSMaxRange(part.card))
        }
        // The line the selection ends in stays what it is, under that page.
        if NSMaxRange(last.card) < end {
            let line = NoteLine(at: end, in: text)
            let indent = text.substring(with: line.range).prefix { $0 == " " || $0 == "\t" }.utf16.count
            kept += piece(from: max(line.range.location, NSMaxRange(last.card)), to: max(line.words, line.range.location + indent))
        }
        if first.line.location <= caret { caret = min(max(caret, Self.title(of: first, in: text).start), Self.title(of: first, in: text).end) }
        return NoteKeys.Edit(range: selection, text: kept, caret: caret)
    }

    /// Whether the selection would leave a part of `card` that is no page any
    /// more: not all of it, nor some of its title's words alone.
    private func isPartlyIn(_ card: PageBlocks.Page) -> Bool {
        let start = card.line.location, end = NSMaxRange(ImageAtoms.content(of: card.card, in: text))
        let from = selection.location, to = NSMaxRange(selection)
        if from <= start, to >= end { return false }
        // Up to its first letter: the newline that comes before it.
        if to == start { return text.lineRange(for: NSRange(location: from, length: 0)).location < from }
        guard to > start, from <= end else { return false }
        let title = Self.title(of: card, in: text)
        return from < title.start || to > title.end
    }

    /// What the selection holds of the note between two places.
    private func piece(from: Int, to: Int) -> String {
        let start = max(from, selection.location)
        return text.substring(with: NSRange(location: start, length: max(0, min(to, NSMaxRange(selection)) - start)))
    }

    private static func title(of page: PageBlocks.Page, in text: NSString) -> (start: Int, end: Int) {
        let line = NoteLine(page.line, in: text)
        return (line.words, max(line.words, line.wordsEnd))
    }
}
