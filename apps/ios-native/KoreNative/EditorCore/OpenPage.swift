import Foundation

/// An open page, or any zoomed block, as its reader sees it: its own lines
/// alone, without the whitespace that nests them in the file, the first one a
/// title and no list item. `NoteKeys` acts on that text, and what it writes
/// goes back into the note under the page's line.
///
/// Foundation only, no view or layout calls: text in, edits out.
struct OpenPage {
    /// One line: where it starts on the page, and in the note with and without
    /// the whitespace it hides.
    private struct Line {
        let shown: Int, whole: Int, words: Int
        var lead: Int { words - whole }
    }

    private(set) var note: NSString
    private(set) var text: NSString
    private var zoom: NSRange
    private var lines: [Line]
    fileprivate var item: ZoomedItem?
    private var hang: String { item?.hang ?? "" }

    init?(_ zoom: NSRange, in note: NSString) {
        guard NSMaxRange(zoom) <= note.length else { return nil }
        self.zoom = zoom
        self.note = note
        item = ZoomedItem(zoom, in: note)
        // A page without its title's marker is none.
        if let item, item.title(in: note).location > NSMaxRange(zoom) { return nil }
        (text, lines) = Self.read(note, zoom, item)
    }

    /// What `key` does in the open page of `whole`, the note; nil when it is
    /// the text view's own.
    func press(_ key: NoteKeys.Key, on whole: NoteKeys.Page) -> NoteKeys.Outcome? {
        let selection = whole.selection
        // What follows the page is out of sight: nothing joins it.
        if case .delete(let range) = key, selection.length == 0, shown(range.location) == text.length, range.location >= selection.location {
            return .init(edits: [], selection: selection)
        }
        if let done = pressOverPage(key, on: whole) ?? pressInTitle(key, on: whole) { return done }
        let page = NoteKeys.Page(text: text, selection: shown(selection), isBulletAfterHeading: whole.isBulletAfterHeading,
                                 joinsDashes: whole.joinsDashes, substitution: whole.substitution.map { .init(range: shown($0.range), original: $0.original) },
                                 indentUnit: hang.hasSuffix("\t") ? "\t" : nil, shut: whole.shut.filter { NSIntersectionRange($0, zoom) == $0 }.map(shown),
                                 keepsThingsWhole: whole.keepsThingsWhole)
        guard let (outcome, numbers, _) = NoteKeys.act(onPage(key), on: page) else { return joinPlainly(key, selection) }
        var after = self, edits: [NoteKeys.Edit] = []
        for edit in outcome.edits { edits.append(after.make(edit)) }
        if let edit = after.nestCaret(at: outcome.selection) { edits.append(edit) }
        let done = NoteKeys.Outcome(edits: edits, selection: after.inNote(outcome.selection),
                                    substitution: outcome.substitution.map { .init(range: after.inNote($0.range), original: $0.original) })
        // Digits for digits, each in its line: the page's lines keep what nests them.
        return done.counting(numbers.map { .init(range: after.inNote($0.range), text: $0.text, caret: 0) }, in: after.note)
    }

    /// A key over the whole page, its hidden marker included: the page stays,
    /// with its `^id` (`ZoomedItem.replaced`), and the key acts on it empty.
    private func pressOverPage(_ key: NoteKeys.Key, on whole: NoteKeys.Page) -> NoteKeys.Outcome? {
        let range: NSRange, typed: String
        switch key {
        case .delete(let deleted): (range, typed) = (deleted, "")
        case .enter, .lineBreak: (range, typed) = (whole.selection, "")
        case .type(let words): (range, typed) = (whole.selection, words)
        case .tab, .backtab, .numbered, .pick: return nil
        }
        guard let over = item?.replaced(range, with: typed, in: note) else { return nil }
        let edit = NoteKeys.Edit(range: over.range, text: over.replacement, caret: over.caret)
        var after = self, left = whole
        after.replace(edit.range, with: edit.text)
        (left.text, left.selection) = (after.note, NSRange(location: edit.caret, length: 0))
        guard key == .enter || key == .lineBreak, let next = after.press(key, on: left) else {
            return .init(edits: [edit], selection: left.selection)
        }
        return .init(edits: [edit] + next.edits, selection: next.selection)
    }

    /// Return in the title starts the page's first line, its id staying where
    /// it is (`ZoomedItem.split`); nothing goes before its first letter.
    private func pressInTitle(_ key: NoteKeys.Key, on whole: NoteKeys.Page) -> NoteKeys.Outcome? {
        let selection = whole.selection
        guard let item else {
            // A section's own heading is the page's first line.
            let isAtStart = selection.length == 0 && NoteLine(at: 0, in: text).heading.map { shown(selection.location) <= NSMaxRange($0) } == true
            return isAtStart && (key == .enter || key == .lineBreak) ? .init(edits: [], selection: selection) : nil
        }
        switch key {
        case .enter, .lineBreak:
            guard let split = item.split(selection, in: note) else { return nil }
            return .init(edits: [.init(range: split.range, text: split.replacement, caret: split.caret)],
                         selection: NSRange(location: split.caret, length: 0))
        case .delete(let range) where selection.length == 0 && selection.location >= NSMaxRange(range):
            return range.location < item.title(in: note).location ? .init(edits: [], selection: selection) : nil
        // The title stays a title: only the `/query` goes.
        case .pick(.marker, let query), .pick(.number, let query):
            guard line(at: shown(query.location)).shown == 0 else { return nil }
            return .init(edits: [.init(range: query, text: "", caret: query.location)], selection: NSRange(location: query.location, length: 0))
        case .numbered where line(at: shown(selection.location)).shown == 0:
            let under = lines.dropFirst().first { $0.words < NSMaxRange(selection) }
            guard let under else { return .init(edits: [], selection: selection) }
            var rest = whole
            rest.selection = NSRange(location: under.words, length: NSMaxRange(selection) - under.words)
            return press(key, on: rest)
        default: return nil
        }
    }

    /// A delete of the newline before a line takes the whitespace the line
    /// hides with it.
    private func joinPlainly(_ key: NoteKeys.Key, _ selection: NSRange) -> NoteKeys.Outcome? {
        guard case .delete(let range) = key, case let shown = deleted(range),
              text.substring(with: shown).contains("\n") else { return nil }
        var after = self
        let edit = after.make(.init(range: shown, text: "", caret: shown.location))
        return .init(edits: [edit], selection: NSRange(location: edit.caret, length: 0))
    }

    // MARK: The page's text

    /// One pass over the page's characters: every key in it reads it.
    private static func read(_ note: NSString, _ zoom: NSRange, _ item: ZoomedItem?) -> (NSString, [Line]) {
        var characters = [unichar](repeating: 0, count: zoom.length)
        note.getCharacters(&characters, range: zoom)
        let isLast = NSMaxRange(zoom) == note.length
        // The newline before what the page does not show is no line of its own.
        if !isLast, characters.last == 10 { characters.removeLast() }
        let room = item.map { BlockModel.width($0.hang[...]) } ?? 0
        var shown: [unichar] = [], lines: [Line] = [], at = 0
        shown.reserveCapacity(characters.count)
        while true {
            let start = at
            if start > 0 { at += ZoomedItem.lead(characters[start...], room: room) }
            lines.append(Line(shown: shown.count, whole: zoom.location + start, words: zoom.location + at))
            guard let newline = characters[at...].firstIndex(of: 10) else { break }
            shown.append(contentsOf: characters[at...newline])
            at = newline + 1
        }
        shown.append(contentsOf: characters[at...])
        // The title's marker says what it is in the list it left, nothing here.
        if let item, case let marker = item.title(in: note).location - zoom.location, marker > 0 {
            for index in 0..<marker { shown[index] = index < marker - 1 ? 120 : 32 }
        }
        return (NSString(characters: shown, length: shown.count), lines)
    }

    private func onPage(_ key: NoteKeys.Key) -> NoteKeys.Key {
        switch key {
        case .delete(let range): .delete(deleted(range))
        case .pick(let pick, let query): .pick(pick, over: shown(query))
        default: key
        }
    }

    /// What a delete takes of the page: before a line's first word it is the
    /// newline, not the whitespace the line hides.
    private func deleted(_ range: NSRange) -> NSRange {
        let shown = shown(range)
        return shown.length > 0 || shown.location == 0 ? shown : NSRange(location: shown.location - 1, length: 1)
    }

    /// A place in the note, on the page: inside hidden whitespace, the line's start.
    private func shown(_ at: Int) -> Int {
        let line = lines.last { $0.whole <= at } ?? lines[0]
        return min(line.shown + max(0, at - line.words), text.length)
    }

    private func shown(_ range: NSRange) -> NSRange {
        let start = shown(range.location)
        return NSRange(location: start, length: shown(NSMaxRange(range)) - start)
    }

    private func line(at shown: Int) -> Line { lines.last { $0.shown <= shown } ?? lines[0] }

    /// A place on the page, in the note. Never in the title's marker, whose
    /// space an empty title's hidden id starts with.
    private func inNote(_ shown: Int) -> Int {
        let line = line(at: shown)
        return max(line.words + shown - line.shown, item?.title(in: note).location ?? 0)
    }

    private func inNote(_ range: NSRange) -> NSRange {
        let start = inNote(range.location)
        return NSRange(location: start, length: inNote(NSMaxRange(range)) - start)
    }

    // MARK: Writing into the note

    /// Makes an edit of the page in the note, every line it writes under the
    /// page's own; returns what it changed there.
    private mutating func make(_ edit: NoteKeys.Edit) -> NoteKeys.Edit {
        let first = line(at: edit.range.location), last = line(at: NSMaxRange(edit.range))
        var range = inNote(edit.range), pieces = edit.text.components(separatedBy: "\n")
        // Whole lines: the one after them keeps the whitespace it has.
        let isWhole = edit.range.length > 0 && last.shown == NSMaxRange(edit.range)
            && (edit.text.hasSuffix("\n") || edit.text.isEmpty && first.shown == edit.range.location)
        if isWhole {
            let start = edit.text.isEmpty ? first.whole : range.location
            range = NSRange(location: start, length: last.whole - start)
        }
        // A line that is left empty needs no whitespace.
        if !isWhole, pieces.count > 1, pieces[0].isEmpty, edit.range.location == first.shown {
            range = NSRange(location: first.whole, length: NSMaxRange(range) - first.whole)
        }
        let under = NSRange(location: NSMaxRange(edit.range), length: text.length - NSMaxRange(edit.range))
        let endsInWords = under.length > 0 && text.character(at: under.location) != 10
        for index in pieces.indices.dropFirst() where !pieces[index].isEmpty || index == pieces.count - 1 && endsInWords && !isWhole {
            pieces[index] = hang + pieces[index]
        }
        // Words on a line that was empty, at the note's margin.
        if edit.range.location == first.shown, first.shown > 0, first.lead == 0, !pieces[0].isEmpty { pieces[0] = hang + pieces[0] }
        let written = pieces.joined(separator: "\n")
        replace(range, with: written)
        return NoteKeys.Edit(range: range, text: written, caret: inNote(edit.caret))
    }

    private mutating func replace(_ range: NSRange, with written: String) {
        note = note.replacingCharacters(in: range, with: written) as NSString
        zoom.length += (written as NSString).length - range.length
        item = item.map { ZoomedItem($0, showing: zoom, in: note) }
        (text, lines) = Self.read(note, zoom, item)
    }

    /// The empty line the caret rests on is one of the page's: what is typed
    /// there stays under its title.
    private mutating func nestCaret(at selection: NSRange) -> NoteKeys.Edit? {
        let line = line(at: selection.location)
        guard selection.length == 0, line.shown > 0, line.lead == 0, !hang.isEmpty, selection.location == line.shown,
              line.shown == text.length || text.character(at: line.shown) == 10 else { return nil }
        let range = NSRange(location: line.whole, length: 0)
        replace(range, with: hang)
        return NoteKeys.Edit(range: range, text: hang, caret: line.whole + (hang as NSString).length)
    }
}

extension NoteKeys {
    /// What `key` does where the caret is: in the title of a page among other
    /// lines, in the page open full size, or in the note.
    static func pressPlainly(_ key: Key, on page: Page, open: PageBlocks.Open) -> Outcome? {
        if let titled = pressInPageTitle(key, on: page, open: open) { return titled }
        guard let zoom = open.zoom else { return press(key, on: page) }
        return OpenPage(zoom, in: page.text)?.press(key, on: page)
    }

    /// In the title of a page that is one block of what is shown, a Return at
    /// its end starts the first line in it, or the line after it when it is
    /// closed; no delete takes what makes it a page. Any other key acts on it
    /// as on any item.
    private static func pressInPageTitle(_ key: Key, on page: Page, open: PageBlocks.Open) -> Outcome? {
        let text = page.text, selection = page.selection, at: Int
        switch key {
        case .enter, .lineBreak: at = selection.location
        case .delete(let range): at = min(selection.location, range.location)
        case .type, .tab, .backtab, .numbered, .pick: return nil
        }
        let line = BlockModel.line(at: at, in: text)
        guard line.location != open.zoom?.location, PageBlocks.isTitle(line, in: text),
              let shown = PageBlocks.all(in: text).first(where: { $0.line == line }), NSMaxRange(selection) <= NSMaxRange(shown.block),
              let inside = OpenPage(shown.block, in: text), let title = inside.item?.title(in: text) else { return nil }
        // Over all of it, or before its first word, it is an item among others.
        if selection.length > 0 ? selection.location < title.location : key == .enter && at <= title.location && title.length > 0 { return nil }
        if selection.length == 0, selection.location >= NSMaxRange(title), NSLocationInRange(selection.location, line), !open.contains(shown) {
            guard case .delete(let range) = key else {
                var page = page
                page.shut.append(shown.block)
                return press(.enter, on: page)
            }
            // What follows its words is out of sight: nothing joins them.
            if range.location >= selection.location { return .init(edits: [], selection: selection) }
        }
        return inside.press(key, on: page)
    }
}
