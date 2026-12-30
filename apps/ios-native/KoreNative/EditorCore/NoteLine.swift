import Foundation

/// A line of a note: what the keys act on, and what the page draws (`onPage`).
struct NoteLine {
    struct Item {
        enum Kind { case bullet, task, number, quote }
        /// What the page draws in place of its mark. A number stays as written.
        enum Mark: Equatable {
            case bullet, task(NoteMarks.TaskState)

            var task: NoteMarks.TaskState? { if case .task(let state) = self { state } else { nil } }
        }

        let kind: Kind
        /// All of it, from the line's start: the quote it is in, its indent and its own marker.
        let marker: NSRange
        /// Its indent, inside the quote it is in.
        let indent: NSRange
        /// Its innermost marker, what leaving it takes off.
        let own: NSRange
        /// `marker` as written.
        let raw: NSString

        var isNested: Bool { kind != .quote && indent.length > 0 }
        var isQuoted: Bool { kind != .quote && indent.location > marker.location }
        /// Only its mark, as an item left empty is saved.
        var isBare: Bool { kind == .bullet && own.length == 1 }
        /// What its box says.
        var task: NoteMarks.TaskState? { kind == .task ? NoteMarks.TaskState(marker: raw as String) : nil }
        var mark: Mark? { kind == .bullet ? .bullet : task.map(Mark.task) }

        /// The marker of the line that follows it.
        func next(isFolded: Bool) -> String {
            let lead = raw.substring(to: ownStart), mark = raw.substring(from: ownStart)
            switch kind {
            // The next task is open, whatever state this one is in; a
            // recurring `+ [ ]` one goes on as one.
            case .task: return lead + (mark.hasPrefix("+") ? "+" : "-") + " [ ] "
            // A folded bullet split in its words: the second half has the
            // lines under it, and opens. A plain `+ ` list keeps its marker.
            case .bullet: return isFolded ? lead + "- " : raw as String
            case .number: return lead + "\((Int(mark.prefix { $0.isNumber }) ?? 0) + 1). "
            case .quote: return raw.hasSuffix(" ") ? raw as String : "\(raw) "
            }
        }

        /// What a line under it, in the same block, starts with.
        var hang: String {
            guard kind != .quote else { return next(isFolded: false) }
            return raw.substring(to: ownStart) + String(repeating: " ", count: own.length)
        }

        private var ownStart: Int { own.location - marker.location }
    }

    let range: NSRange
    /// Where its text ends, the newline left out.
    let end: Int
    /// The marks of a title, `## `: at the margin, in the text of an item
    /// (`  ## b` under `- a`), or an item's own words (`- ## a`). Set in under
    /// no item, it is plain text.
    let heading: NSRange?
    let item: Item?
    /// Its item when it is one of a list: no quote, nor in one.
    var listItem: Item? { item.flatMap { $0.kind == .quote || $0.isQuoted ? nil : $0 } }
    private let text: NSString

    private typealias Marks = (item: NSRegularExpression, quote: NSRegularExpression)
    /// The marks the keys write, and act on.
    private static let typed: Marks = (
        try! NSRegularExpression(pattern: #"^((?:[ \t]*(?:> ?)+)?)([ \t]*)(?:([-*+] \#(TaskMarks.box) )|([-*+] )|(\d+\. ))"#),
        try! NSRegularExpression(pattern: #"^[ \t]*(?:> ?)*(> ?)"#))
    /// All that Markdown has. A box makes a task of a bullet only: after a
    /// number it is words, as in Tauri (core's round-task.ts).
    private static let drawn: Marks = (
        try! NSRegularExpression(pattern: #"^()([ \t]*)(?:([-*+][ \t]+\#(TaskMarks.box)[ \t]+)|([-*+](?:[ \t]+|$))|(\d{1,9}[.)][ \t]+))"#),
        try! NSRegularExpression(pattern: #"^[ \t]*(> ?)"#))
    private static let title = try! NSRegularExpression(pattern: #"^([ \t]*)("# + BlockModel.headingMarks + ")")
    private static let itemTitle = try! NSRegularExpression(pattern: BlockModel.headingMarks)

    init(at offset: Int, in text: NSString) { self.init(BlockModel.line(at: offset, in: text), in: text) }

    /// `upTo` reads the line only as far as the caret there.
    init(_ range: NSRange, upTo: Int = .max, in text: NSString) { self.init(range, upTo: upTo, marks: Self.typed, in: text) }

    /// The line as both pages draw it: `1)` is a number too, a tab or more
    /// spaces may follow a mark, and a `-` alone is an empty item. A quote is
    /// its first `>`, with the rest in `quoted`. `range` may leave out the
    /// spaces that only nest the line.
    static func onPage(_ range: NSRange, in text: NSString) -> NoteLine { NoteLine(range, upTo: .max, marks: drawn, in: text) }
    static func onPage(_ line: String) -> NoteLine { onPage(NSRange(location: 0, length: line.utf16.count), in: line as NSString) }

    /// What a quote holds on this line, as the page draws it.
    var quoted: NoteLine? {
        guard let item, item.kind == .quote else { return nil }
        return .onPage(NSRange(location: NSMaxRange(item.marker), length: end - NSMaxRange(item.marker)), in: text)
    }

    private init(_ range: NSRange, upTo: Int, marks: Marks, in text: NSString) {
        self.text = text
        self.range = range
        var end = NSMaxRange(range)
        while end > range.location, [10, 13].contains(text.character(at: end - 1)) { end -= 1 }
        end = min(upTo, end)
        self.end = end
        let raw = text.substring(with: NSRange(location: range.location, length: end - range.location))
        let whole = NSRange(location: 0, length: end - range.location)
        let placed = { (found: NSRange) in NSRange(location: range.location + found.location, length: found.length) }
        if let found = Self.title.firstMatch(in: raw, range: whole) {
            heading = found.range(at: 1).length == 0 || BlockModel.item(over: range, in: text) != nil ? placed(found.range(at: 2)) : nil
            item = nil
            return
        }
        guard !EditorSyntax.isRule(raw) else { (heading, item) = (nil, nil); return }
        if let found = marks.item.firstMatch(in: raw, range: whole) {
            let kinds: [Item.Kind] = [.task, .bullet, .number]
            let kind = kinds.indices.first { found.range(at: 3 + $0).location != NSNotFound } ?? 1
            let item = Item(kind: kinds[kind], marker: placed(found.range), indent: placed(found.range(at: 2)),
                            own: placed(found.range(at: 3 + kind)), raw: (raw as NSString).substring(with: found.range) as NSString)
            guard !item.isBare || !Self.isUnderWords(range, in: text) else { (heading, self.item) = (nil, nil); return }
            let words = NSRange(location: found.range.length, length: whole.length - found.range.length)
            heading = item.isQuoted ? nil : Self.itemTitle.firstMatch(in: raw, options: .anchored, range: words).map { placed($0.range) }
            self.item = item
        } else if let found = marks.quote.firstMatch(in: raw, range: whole) {
            heading = nil
            item = Item(kind: .quote, marker: placed(found.range), indent: NSRange(location: range.location, length: 0),
                        own: placed(found.range(at: 1)), raw: (raw as NSString).substring(with: found.range) as NSString)
        } else {
            (heading, item) = (nil, nil)
        }
    }

    /// Whether the line is right under one of plain words: a lone `-` there
    /// underlines them in Markdown, and starts no list.
    private static func isUnderWords(_ range: NSRange, in text: NSString) -> Bool {
        let line = text.lineRange(for: range)
        guard line.location > 0 else { return false }
        let above = text.substring(with: text.lineRange(for: NSRange(location: line.location - 1, length: 0)))
        // Words further in belong to the item above, which the dash comes after.
        return !endsItem(above) && above.range(of: #"^\s*(?:[-*+]|\d+[.)])(?:\s|$)"#, options: .regularExpression) == nil
            && BlockModel.width(of: above) <= BlockModel.width(of: text.substring(with: line))
    }

    /// `line` is none an item's words run on through: blank, a title, a quote,
    /// code, a divider, a table's row or an embed.
    static func endsItem(_ line: String) -> Bool {
        let words = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty || EditorSyntax.isRule(words) || ["#", ">", "```", "|", "!["].contains { words.hasPrefix($0) }
    }

    /// The kind of list item `mark` (`1. `) makes; nil when it makes none.
    static func kind(of mark: String) -> Item.Kind? {
        NoteLine(NSRange(location: 0, length: (mark as NSString).length), in: mark as NSString).listItem?.kind
    }

    /// The marks of the title on `line`, nil when it has none.
    static func heading(on line: NSRange, in text: NSString) -> NSRange? { headed(line, in: text)?.heading }

    /// `line` when it is a title: a look at what follows its first `#`,
    /// before it is read.
    static func headed(_ line: NSRange, in text: NSString) -> NoteLine? {
        var after = text.range(of: "#", options: .literal, range: line).location
        guard after != NSNotFound else { return nil }
        while after < NSMaxRange(line), text.character(at: after) == 35 { after += 1 }
        guard after < NSMaxRange(line), [32, 9, 0xA0].contains(text.character(at: after)) else { return nil }
        let read = NoteLine(line, in: text)
        return read.heading == nil ? nil : read
    }

    /// How high its title is, 1 to 6; nil when it is none.
    var level: Int? { heading.map { $0.length - 1 } }

    /// A title on its own, with a section under it. One that is an item's
    /// words has what is under the item.
    var isTitle: Bool { heading != nil && item == nil }

    /// All that comes before its words, from the line's start but for the
    /// indent of a title.
    var marker: NSRange? {
        guard let item else { return heading }
        return heading.map { NSUnionRange(item.marker, $0) } ?? item.marker
    }

    /// Where its words end: before the `^id` that names it.
    var wordsEnd: Int { id?.location ?? end }

    /// What ends it, a Windows newline whole; empty on a note's last line.
    var newline: NSRange { NSRange(location: end, length: NSMaxRange(range) - end) }

    /// Where its words start: past its marker, and past the `[!kind]` a
    /// callout opens with. The page draws those in their own way, so a letter
    /// written before here breaks the block, and shows where nobody put it.
    var words: Int {
        let start = marker.map(NSMaxRange) ?? range.location
        guard item?.kind == .quote, EditorSyntax.callout(text, range)?.first == true,
              let head = EditorSyntax.calloutHead.firstMatch(in: text.substring(with: NSRange(location: range.location, length: end - range.location)),
                                                             range: NSRange(location: 0, length: end - range.location)) else { return start }
        return range.location + head.range(at: 3).location
    }

    /// `range` is words that no edit can make part of its mark, or of another
    /// line's: past the letter they start with.
    func isInWords(_ range: NSRange) -> Bool {
        let start = words
        guard start < range.location, NSMaxRange(range) <= end else { return false }
        return text.rangeOfCharacter(from: .letters, range: text.rangeOfComposedCharacterSequence(at: start)).location == start
    }

    /// Whether `replacement` over `range` changes the words of one line, and
    /// neither what the line is nor where another one stands.
    static func isOnlyWords(_ range: NSRange, _ replacement: String, in text: NSString) -> Bool {
        !replacement.contains(where: \.isNewline) && NoteLine(at: range.location, in: text).isInWords(range)
    }

    /// The `^id` that names the line, the space before it included but for its marker's.
    var id: NSRange? {
        guard let tail = BlockIds.tail(of: text.substring(with: NSRange(location: range.location, length: end - range.location))) else { return nil }
        let start = max(range.location + tail.location, marker.map(NSMaxRange) ?? 0)
        return NSRange(location: start, length: range.location + NSMaxRange(tail) - start)
    }

    /// The item, or the quote around one, whose words start at `offset`.
    func item(endingAt offset: Int) -> Item? {
        guard let item, NSMaxRange(item.marker) != offset else { return item }
        guard item.isQuoted, offset == item.indent.location else { return nil }
        return NoteLine(range, upTo: offset, in: text).item
    }

    func hasWords(after marker: NSRange) -> Bool {
        text.character(at: NSMaxRange(marker)) != 32
    }

    /// The whitespace the line starts with, as far as `offset`.
    func indent(upTo offset: Int) -> String {
        String(text.substring(with: NSRange(location: range.location, length: offset - range.location)).prefix { $0 == " " || $0 == "\t" })
    }

    private static let rightToLeft = CharacterSet(charactersIn: "\u{590}"..."\u{8FF}")
        .union(CharacterSet(charactersIn: "\u{FB1D}"..."\u{FDFF}")).union(CharacterSet(charactersIn: "\u{FE70}"..."\u{FEFF}"))
        .union(CharacterSet(charactersIn: "\u{10800}"..."\u{10FFF}")).union(CharacterSet(charactersIn: "\u{1E800}"..."\u{1EFFF}"))
        .intersection(.letters)

    /// Arabic, Hebrew and the like somewhere on `line`: a look, before the line is read.
    static func hasRightToLeftLetters(_ line: NSRange, in text: NSString) -> Bool {
        text.rangeOfCharacter(from: rightToLeft, range: line).location != NSNotFound
    }

    /// Its words, the marker aside, start with a letter written from right to left.
    var isRightToLeft: Bool {
        let start = marker.map(NSMaxRange) ?? range.location, words = NSRange(location: start, length: max(0, end - start))
        let first = text.rangeOfCharacter(from: .letters, range: words)
        return first.location != NSNotFound && Self.hasRightToLeftLetters(first, in: text)
    }

    /// Code or the properties, where a mark is only a character: the lines
    /// between the fences and the closing one, never the opening one.
    var isLiteral: Bool {
        let protected = BlockModel.protectedRanges(text)
        return isCode(protected.fences) || protected.frontmatter.map { NSLocationInRange(range.location, $0) } == true
    }

    var isCode: Bool { isCode(BlockModel.fences(in: text)) }

    private func isCode(_ fences: [NSRange]) -> Bool {
        fences.contains { $0.location != range.location && BlockModel.holds($0, range, in: text) }
    }
}
