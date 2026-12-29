import Foundation

/// Bold, italic, strike, code and highlight are the Markdown around the
/// words (`**`, `*`, `~~`, `` ` ``, `==`): one function wraps a selection in
/// its marks, or takes them off when they are already there, the way Craft's
/// format bar and Cmd+B behave. Pure, so the bar, the edit menu and the
/// keyboard share it and tests pin it.
enum InlineFormat: String, CaseIterable {
    case bold = "**", italic = "*", strike = "~~", code = "`", highlight = "=="

    var title: String {
        switch self {
        case .bold: "Bold"
        case .italic: "Italic"
        case .strike: "Strikethrough"
        case .code: "Code"
        case .highlight: "Highlight"
        }
    }

    var icon: String {
        switch self {
        case .bold: "Bold"
        case .italic: "Italic"
        case .strike: "Strikethrough"
        case .code: "Code"
        case .highlight: "Highlight"
        }
    }

    /// One edit: replace `range` with `text`, then select `selection`.
    struct Edit: Equatable {
        let range: NSRange
        let text: String
        let selection: NSRange
    }

    /// The small changes one edit is made of, and where the places around them go.
    fileprivate struct Changes {
        private var all: [BlockOps.Edit] = []

        mutating func insert(_ text: String, at place: Int) { replace(NSRange(location: place, length: 0), with: text) }

        mutating func replace(_ range: NSRange, with text: String) { all.append((range, text)) }

        /// Takes `pair`'s marks off.
        mutating func unwrap(_ pair: InlinePairs.Pair) {
            replace(NSRange(location: pair.whole.location, length: pair.words.location - pair.whole.location), with: "")
            replace(NSRange(location: NSMaxRange(pair.words), length: NSMaxRange(pair.whole) - NSMaxRange(pair.words)), with: "")
        }

        /// One edit of them all, `selection` kept to the words inside the marks
        /// at its ends. Nil when there are none.
        func edit(of text: NSString, selecting selection: NSRange) -> Edit? {
            // What touches is one change.
            let changes = all.sorted { ($0.range.location, $0.range.length) < ($1.range.location, $1.range.length) }
                .reduce(into: [BlockOps.Edit]()) { joined, next in
                    guard let last = joined.last, NSMaxRange(last.range) >= next.range.location else { return joined.append(next) }
                    joined[joined.count - 1] = (NSUnionRange(last.range, next.range), last.replacement + next.replacement)
                }
            guard let merged = BlockOps.merged(changes, in: text) else { return nil }
            // At a change a start stands after it, and an end before it.
            func place(_ old: Int, isStart: Bool) -> Int {
                var moved = 0
                for change in changes {
                    if NSMaxRange(change.range) >= old, change.range.location <= old {
                        return change.range.location + moved + (isStart ? (change.replacement as NSString).length : 0)
                    }
                    guard change.range.location < old else { break }
                    moved += BlockOps.gain(change)
                }
                return old + moved
            }
            let from = place(selection.location, isStart: true)
            let to = selection.length == 0 ? from : place(NSMaxRange(selection), isStart: false)
            return Edit(range: merged.range, text: merged.replacement, selection: NSRange(location: from, length: max(0, to - from)))
        }
    }

    /// Toggles `self` on the selection, each line and each cell with marks of
    /// its own: off when all its words have them, else on. An empty selection
    /// takes the word under the caret, or between words opens an empty pair
    /// with the caret inside it. Nil where no words are selected, as in a code
    /// block. `open`: the pages open in the note.
    func toggle(in text: NSString, selection: NSRange, open: PageBlocks.Open = .init()) -> Edit? {
        var selection = selection
        if selection.length == 0 {
            guard let word = Self.word(in: text, at: selection.location) else {
                return Edit(range: selection, text: rawValue + rawValue, selection: NSRange(location: selection.location + rawValue.count, length: 0))
            }
            selection = word
        }
        let pieces = SelectedWords.all(in: selection, of: text, open: open).compactMap { piece in
            let pairs = InlinePairs(in: piece.place, of: text, selecting: piece.range)
            return pairs.words(in: piece.range, of: text).map { (words: $0, pairs: pairs, isMarked: pairs.holds(self, over: $0, in: text)) }
        }
        let isOn = pieces.allSatisfy(\.isMarked)
        var changes = Changes(), changed: NSRange?
        for (words, pairs, isMarked) in pieces {
            let whole = pairs.whole(words, for: self, isLeaving: isOn), shown = pairs.shown(whole, from: words, in: text)
            if isOn { unmark(whole, pairs, in: text, &changes) } else if !isMarked { mark(whole, pairs, &changes) }
            changed = changed.map { NSUnionRange($0, shown) } ?? shown
        }
        return changed.flatMap { changes.edit(of: text, selecting: $0) }
    }

    /// Where a caret at `caret`, inside the words `edit` marks, is after it: at the same letter.
    func place(of caret: Int, in text: NSString, after edit: Edit) -> Int {
        guard caret > edit.range.location else { return caret }
        guard caret <= NSMaxRange(edit.range) else { return caret + (edit.text as NSString).length - edit.range.length }
        let marks = Set(Self.allCases.flatMap { $0.rawValue.utf16 }), written = Array(edit.text.utf16)
        var letters = text.substring(with: NSRange(location: edit.range.location, length: caret - edit.range.location)).utf16.filter { !marks.contains($0) }.count
        var place = 0
        while letters > 0, place < written.count {
            if !marks.contains(written[place]) { letters -= 1 }
            place += 1
        }
        return edit.range.location + place
    }

    /// The marks around `words`, which take in those of the same kind they meet.
    private func mark(_ words: NSRange, _ pairs: InlinePairs, _ changes: inout Changes) {
        let met = (pairs.marks[self] ?? []).filter { NSMaxRange($0.whole) >= words.location && $0.whole.location <= NSMaxRange(words) }
        let all = met.reduce(words) { NSUnionRange($0, $1.whole) }
        changes.insert(rawValue, at: all.location)
        met.forEach { changes.unwrap($0) }
        changes.insert(rawValue, at: NSMaxRange(all))
    }

    /// The marks off `words`; what stands beside them in the same pair keeps its own.
    private func unmark(_ words: NSRange, _ pairs: InlinePairs, in text: NSString, _ changes: inout Changes) {
        for pair in pairs.marks[self] ?? [] where NSIntersectionRange(pair.whole, words).length > 0 {
            let before = NSRange(location: pair.words.location, length: max(0, words.location - pair.words.location))
            let after = NSRange(location: min(NSMaxRange(words), NSMaxRange(pair.words)), length: max(0, NSMaxRange(pair.words) - NSMaxRange(words)))
            changes.unwrap(pair)
            for rest in [before, after].map({ EditorSyntax.words(ofCell: $0, in: text) }) where rest.length > 0 {
                changes.insert(rawValue, at: rest.location)
                changes.insert(rawValue, at: NSMaxRange(rest))
            }
        }
    }

    /// The marks all the words selected have: the bar shows them as on, and a
    /// tap takes them off.
    static func applied(in text: NSString, selection: NSRange, open: PageBlocks.Open = .init()) -> Set<InlineFormat> {
        var on: Set<InlineFormat>?
        SelectedWords.each(in: selection, of: text, open: open) { piece in
            let pairs = InlinePairs(in: piece.place, of: text, selecting: piece.range)
            guard let words = pairs.words(in: piece.range, of: text) else { return true }
            on = (on ?? Set(allCases)).filter { pairs.holds($0, over: words, in: text) }
            return on?.isEmpty == false
        }
        return on ?? []
    }

    /// The link around the selection: `[words](url)` with the address given,
    /// else with the caret where the address goes.
    static func link(in text: NSString, selection: NSRange, address: String?) -> Edit {
        var sel = selection
        if sel.length == 0, let word = word(in: text, at: sel.location) { sel = word }
        let words = text.substring(with: sel)
        if let address {
            let made = "[\(words)](\(address))"
            return Edit(range: sel, text: made, selection: NSRange(location: sel.location + (made as NSString).length, length: 0))
        }
        let made = "[\(words)]()"
        return Edit(range: sel, text: made, selection: NSRange(location: sel.location + (made as NSString).length - 1, length: 0))
    }

    /// The link an address pasted over selected words makes of them. Nil over a
    /// line's marker or more lines: there it takes their place.
    static func pastedLink(_ address: String, over selection: NSRange, in text: NSString) -> Edit? {
        guard selection.length > 0, selection.location >= NoteLine(at: selection.location, in: text).words else { return nil }
        let words = text.substring(with: selection)
        return words.contains("\n") || words.contains("]") ? nil : link(in: text, selection: selection, address: address)
    }

    /// The word the caret touches, if any (letters, digits, `'`, `-`).
    static func word(in text: NSString, at offset: Int) -> NSRange? {
        func isWord(_ i: Int) -> Bool {
            guard i >= 0, i < text.length, let scalar = Unicode.Scalar(text.character(at: i)) else { return false }
            return CharacterSet.alphanumerics.contains(scalar) || scalar == "'" || scalar == "-"
        }
        var start = offset, end = offset
        while isWord(start - 1) { start -= 1 }
        while isWord(end) { end += 1 }
        return end > start ? NSRange(location: start, length: end - start) : nil
    }
}

/// The words selected, to link once a note or an address is picked: a link for
/// each line and each cell. A link is never put in, or around, another one.
struct WordsToLink {
    private let selection: NSRange
    private let selected: String
    private let open: PageBlocks.Open
    /// The words, when they are all of one line: what the picker looks for first.
    let label: String?

    /// Nil where no words selected can take a link. `open`: the pages open in the note.
    init?(in text: NSString, selection: NSRange, open: PageBlocks.Open) {
        guard NSMaxRange(selection) <= text.length else { return nil }
        let pieces = Self.pieces(in: text, selection, open)
        guard let first = pieces.first else { return nil }
        (self.selection, selected, self.open) = (selection, text.substring(with: selection), open)
        label = pieces.count == 1 ? text.substring(with: first.range) : nil
    }

    /// The links `write` makes, the caret after the last. Nil when a sync or an
    /// agent changed the words meanwhile.
    func edit(in text: NSString, _ write: (String) -> String) -> InlineFormat.Edit? {
        guard NSMaxRange(selection) <= text.length, text.substring(with: selection) == selected else { return nil }
        let pieces = Self.pieces(in: text, selection, open)
        var changes = InlineFormat.Changes()
        for piece in pieces {
            let link = write(text.substring(with: piece.range))
            // In a cell a bare pipe would end it.
            changes.replace(piece.range, with: piece.isInCell ? link.replacingOccurrences(of: #"(?<!\\)\|"#, with: #"\\|"#, options: .regularExpression) : link)
        }
        return pieces.last.flatMap { changes.edit(of: text, selecting: NSRange(location: NSMaxRange($0.range), length: 0)) }
    }

    private static func pieces(in text: NSString, _ selection: NSRange, _ open: PageBlocks.Open) -> [SelectedWords] {
        SelectedWords.all(in: selection, of: text, open: open).compactMap { piece in
            let pairs = InlinePairs(in: piece.place, of: text, selecting: piece.range)
            guard let words = pairs.words(in: piece.range, of: text).map({ pairs.whole($0, for: nil) }),
                  !(pairs.links.map(\.whole) + pairs.solid).contains(where: { NSIntersectionRange($0, words).length > 0 }) else { return nil }
            var piece = piece
            piece.range = words
            return piece
        }
    }
}
