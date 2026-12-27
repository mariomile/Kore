import Foundation

/// Pages inside a note (Tauri's sub pages: core sub-page.ts,
/// page-block-plugin.ts, page-block-commands.ts): a bullet whose first line
/// ends in a hidden `^page-…` id. It stays in the note with the lines under
/// it; a closed page reads as one card, an open one as the zoomed block.
///
/// Foundation only, no view or layout calls: text in, ranges and edits out.
/// `EmbedSyntax` reads a line's page id and its title.
enum PageBlocks {
    struct Page: Equatable {
        /// The page's own line, its newline included.
        let line: NSRange
        /// That line and every line under it.
        let block: NSRange
    }

    // MARK: Turning a block into a page and back

    enum Toggle: Equatable {
        case edit(range: NSRange, replacement: String)
        /// Why the block stays as it is, in words for the person.
        case refused(String)
    }

    /// A line that only draws a rule.
    private static let rule = #"^\s*([-*_])( *\1){2,}\s*$"#
    static let notAPage = "This block cannot be a page."
    static let linkedLine = "Other notes link to this line, so it stays a block."

    /// The line that names the block around `location`: the list item an
    /// indented paragraph belongs to, else the line itself.
    static func ownLine(at location: Int, in text: NSString) -> NSRange {
        let line = BlockModel.line(at: location, in: text)
        let raw = text.substring(with: line)
        let width = BlockModel.width(of: raw)
        guard width > 0, !BlockModel.isItem(raw), !BlockModel.isBlank(raw) else { return line }
        var above = line
        while above.location > 0 {
            above = text.lineRange(for: NSRange(location: above.location - 1, length: 0))
            let words = text.substring(with: above)
            if BlockModel.isBlank(words) || BlockModel.width(of: words) >= width { continue }
            return BlockModel.isItem(words) ? above : line
        }
        return line
    }

    /// Whether `line` is a page's own line.
    static func isTitle(_ line: NSRange, in text: NSString) -> Bool {
        EmbedSyntax.pageId(text.substring(with: ImageAtoms.content(of: line, in: text))) != nil
    }

    /// Page on `blocks`, the ones selected: one page of them all, or with
    /// fewer than two the block around `location` turned (`toggled`).
    static func turned(_ blocks: [NSRange], at location: Int, in text: NSString) -> Toggle {
        gathered(blocks, in: text).map { .edit(range: $0.range, replacement: $0.replacement) } ?? toggled(at: location, in: text)
    }

    /// The edit that makes the block around `location` a page, the lines under
    /// it left where they are, or a page an ordinary block again: words, with
    /// what it held under them, or an item when it is one of a list.
    static func toggled(at location: Int, in text: NSString) -> Toggle {
        let line = ownLine(at: location, in: text)
        let content = ImageAtoms.content(of: line, in: text)
        let raw = text.substring(with: content)
        let tail = marker(in: raw)
        if let tail, EmbedSyntax.pageId(raw) != nil {
            if !isInList(line, in: text), let edit = unpaged(line, into: "", keepIndent: true, in: text) { return .edit(range: edit.range, replacement: edit.replacement) }
            return .edit(range: NSRange(location: content.location + tail.location, length: tail.length), replacement: "")
        }
        let protected = BlockModel.protectedRanges(text)
        guard protected.frontmatter.map({ NSLocationInRange(line.location, $0) }) != true,
              BlockModel.atom(at: line, in: text, fences: protected.fences) == nil else { return .refused(notAPage) }
        guard tail != nil || BlockIds.id(of: raw) == nil else { return .refused(linkedLine) }
        guard raw.range(of: rule, options: .regularExpression) == nil else { return .refused(notAPage) }
        let rest = raw.drop { $0 == " " || $0 == "\t" }
        let bullet = rest.hasPrefix("+ ") || rest.hasPrefix("* ") ? String(rest.prefix(2)) : "- "
        // (A line that kept its id when it lost its marker is that page again.)
        let id = tail.map { (raw as NSString).substring(with: $0).trimmingCharacters(in: .whitespaces) } ?? "^" + freshId(in: text)
        return .edit(range: content, replacement: raw.prefix(raw.count - rest.count) + bullet + named(words(of: raw).text, id))
    }

    /// A title's words and the id after them.
    private static func named(_ words: String, _ id: String) -> String {
        words + (words.isEmpty || words.hasSuffix(" ") || words.hasSuffix("\t") ? "" : " ") + id
    }

    /// The words of a line, its marker, a heading's marks and a hidden `^id`
    /// gone (`- ## Trip ^page-…` says `Trip`), and whether it is a heading.
    private static func words(of raw: String) -> (text: String, isHeading: Bool) {
        let line = hiddenId(in: raw).map { (raw as NSString).substring(to: $0.location) } ?? raw
        var words = line.drop { $0 == " " || $0 == "\t" }, isHeading = BlockModel.isHeading(String(words))
        if let mark = words.range(of: BlockOps.markerPattern, options: .regularExpression) {
            let isItem = BlockModel.isItem(String(words))
            words = words[mark.upperBound...]
            if isItem, let marks = words.range(of: #"^#{1,6} "#, options: .regularExpression) {
                words = words[marks.upperBound...]
                isHeading = true
            }
        }
        return (String(words), isHeading)
    }

    /// Whether the page on `line` is one of a list's items: under one, or
    /// right over or under another, that is no page.
    private static func isInList(_ line: NSRange, in text: NSString) -> Bool {
        let isPlainItem = { (at: Int) -> Bool in
            let line = text.lineRange(for: NSRange(location: at, length: 0))
            return BlockModel.isItem(text.substring(with: line)) && !isTitle(line, in: text)
        }
        if let item = BlockModel.item(over: line, in: text) { return isPlainItem(item.location) }
        let end = NSMaxRange(BlockModel.block(at: line, in: text))
        let above = BlockModel.sibling(of: line, up: true, in: text), below = BlockModel.sibling(of: line, up: false, in: text)
        return above.map { NSMaxRange($0) == line.location && isPlainItem($0.location) } == true
            || below.map { $0.location == end && isPlainItem($0.location) } == true
    }

    /// The edit that makes the page on `line` a block with the marker `prefix`:
    /// its id goes. An item keeps what the page held under it; of any other
    /// kind that comes out to its level, set apart where Markdown would run
    /// the two together. The same for a line that kept a page's id when it
    /// lost its marker; nil for every other line.
    static func unpaged(_ line: NSRange, into prefix: String, keepIndent: Bool, in text: NSString) -> BlockOps.Edit? {
        let content = ImageAtoms.content(of: line, in: text)
        guard let tail = marker(in: text.substring(with: content)), case let protected = BlockModel.protectedRanges(text),
              !(protected.fences + [protected.frontmatter].compactMap { $0 }).contains(where: { NSLocationInRange(line.location, $0) }) else { return nil }
        let title = text.substring(with: NSRange(location: content.location, length: tail.location)) as NSString
        let mark = BlockOps.retyped(NSRange(location: 0, length: title.length), prefix: prefix, keepIndent: keepIndent, in: title)
        let head = title.replacingCharacters(in: mark.range, with: mark.replacement)
        if BlockModel.isItem(prefix) { return (content, head) }

        let block = BlockModel.block(at: line, in: text, fences: protected.fences), depth = keepIndent ? indent(of: head) : ""
        let held = NSRange(location: NSMaxRange(line), length: NSMaxRange(block) - NSMaxRange(line))
        let under = BlockOps.unindented(BlockOps.lines(of: held, in: text).lines).map { BlockModel.isBlank($0) ? $0 : depth + $0 }
        // (A page with no name leaves no empty line over what it held.)
        var lines = held.length > 0 && prefix.isEmpty && BlockModel.isBlank(head) ? Array(under.drop { BlockModel.isBlank($0) }) : [head]
        if held.length > 0, lines == [head] { lines += (BlockGaps.joins(under[0], to: head) ? [""] : []) + under }
        return (block, BlockGaps.apart(lines, inPlaceOf: block, in: text))
    }

    /// The edit that makes one page of `picked`, the blocks selected: named
    /// after the first heading among them, else after the first block with
    /// words, and holding the rest in the order it stood. The page takes the
    /// place and the depth of the first. Nil for one block (`toggled`).
    static func gathered(_ picked: [NSRange], in text: NSString) -> BlockOps.Edit? {
        let blocks = BlockOps.outermost(picked), fences = BlockModel.fences(in: text)
        guard blocks.count > 1 else { return nil }
        let names = blocks.compactMap { Name($0, in: text, fences: fences) }
        let name = names.first { $0.isHeading } ?? names.first
        // How many blank lines part a block from the one before it; nil with
        // another block between.
        let gaps = [nil] + zip(blocks, blocks.dropFirst()).map { above, below -> Int? in
            let between = NSRange(location: NSMaxRange(above), length: below.location - NSMaxRange(above))
            return BlockGaps.isBlank(text, between) ? BlockOps.lines(of: between, in: text).lines.count - (between.length == 0 ? 1 : 0) : nil
        }

        let id = name?.pageId ?? "^" + freshId(in: text)
        let depth = indent(of: text.substring(with: blocks[0])), title = "- " + named(name?.words ?? "", id)
        var held: [String] = [], last: (head: String, width: Int)?, isTitleOver = false
        for (block, gap) in zip(blocks, gaps) {
            var lines = BlockOps.lines(of: block, in: text).lines
            if block == name?.block, name?.isLinked == false {
                isTitleOver = true
                lines = Array(lines.dropFirst().drop { BlockModel.isBlank($0) })
            }
            guard let width = lines.first.map(BlockModel.width) else { continue }
            lines = BlockOps.unindented(lines)
            let blanks: Int = if let last {
                if !isTitleOver, let gap {
                    gap == 0 && width != last.width && BlockGaps.joins(lines[0], to: held[held.count - 1]) ? 1 : gap
                } else {
                    BlockModel.isHeading(last.head) || !isTitleOver && BlockModel.isItem(last.head) && BlockModel.isItem(lines[0]) ? 0 : 1
                }
            } else {
                BlockGaps.joins(lines[0], to: title) ? 1 : 0
            }
            held += Array(repeating: "", count: blanks) + lines
            (last, isTitleOver) = ((lines[0], width), false)
        }

        let step = depth + BlockModel.indentUnit(text)
        let page = [depth + title] + held.map { BlockModel.isBlank($0) ? $0 : step + $0 }
        let together = gaps.dropFirst().prefix { $0 != nil }.count + 1
        let place = NSUnionRange(blocks[0], blocks[together - 1])
        let gone = BlockOps.removals(of: Array(blocks[together...]), in: text).map { (range: $0, replacement: "") }
        return BlockOps.merged([(place, BlockGaps.apart(page, inPlaceOf: place, in: text))] + gone, in: text)
    }

    /// Where the caret stands once `edit`, one of those above, is in: after the
    /// words of the page's title, or of the line it became.
    static func caret(after edit: BlockOps.Edit) -> Int {
        let written = edit.replacement as NSString
        var at = 0
        while at < written.length {
            let line = written.lineRange(for: NSRange(location: at, length: 0)), raw = written.substring(with: ImageAtoms.content(of: line, in: written))
            if !BlockModel.isBlank(raw) { return edit.range.location + at + (hiddenId(in: raw)?.location ?? (raw as NSString).length) }
            at = NSMaxRange(line)
        }
        return edit.range.location
    }

    /// `edit`, one of those above, with a line after it to go on writing on
    /// when it ends the note in a card.
    static func withLineUnder(_ edit: BlockOps.Edit, zoom: NSRange?, in text: NSString) -> BlockOps.Edit {
        guard NSMaxRange(edit.range) == text.length, !edit.replacement.hasSuffix("\n"),
              case let after = text.replacingCharacters(in: edit.range, with: edit.replacement) as NSString,
              card(at: caret(after: edit), among: closed(all(in: after), zoom: zoom), in: after) != nil else { return edit }
        return (edit.range, edit.replacement + "\n")
    }

    /// Whether `edits` reach the title of the page being read (`zoom`), which
    /// has to close first: it may be no page after them.
    static func touchesOpen(_ zoom: NSRange?, _ edits: [BlockOps.Edit], in text: NSString) -> Bool {
        guard let zoom, case let title = BlockModel.line(at: zoom.location, in: text), isTitle(title, in: text) else { return false }
        return edits.contains { $0.range.location < NSMaxRange(title) }
    }

    /// What a block selected with others can call their page.
    private struct Name {
        let block: NSRange, words: String, isHeading: Bool
        /// The `^page-…` of a block that is a page already: it stays that page.
        let pageId: String?
        /// Whether links lead to its line, which then stays as it is, in the page.
        let isLinked: Bool

        /// Nil for a block with no words of its own: code, a table, a callout,
        /// a picture, an embed, a divider.
        init?(_ block: NSRange, in text: NSString, fences: [NSRange]) {
            let line = text.lineRange(for: NSRange(location: block.location, length: 0)), content = ImageAtoms.content(of: line, in: text)
            let raw = text.substring(with: content), (words, isHeading) = PageBlocks.words(of: raw)
            guard !BlockModel.isBlank(words), !EditorSyntax.isRule(raw), BlockModel.whole(at: line, in: text, fences: fences) == nil,
                  ImageAtoms.pictureLine(content, in: text) == nil, EmbedSyntax.noteEmbed(raw) == nil, EmbedSyntax.fileEmbed(raw) == nil else { return nil }
            (self.block, self.words, self.isHeading) = (block, words, isHeading)
            pageId = marker(in: raw).map { (raw as NSString).substring(with: $0).trimmingCharacters(in: .whitespaces) }
            isLinked = pageId == nil && BlockIds.id(of: raw) != nil
        }
    }

    /// The space and `^page-…` a line ends with, a page's or one left on a
    /// line that is none; nil on any other line.
    private static func marker(in raw: String) -> NSRange? {
        BlockIds.id(of: raw)?.hasPrefix("page-") == true ? hiddenId(in: raw) : nil
    }

    /// The hidden `^id` a line ends with, one with no words too.
    private static func hiddenId(in raw: String) -> NSRange? {
        BlockIds.tail(of: raw) ?? BlockIds.hiddenTail(raw).map { NSRange(location: $0.start, length: (raw as NSString).length - $0.start) }
    }

    /// Where on `raw`, a line with no newline, the mark of a page is out of
    /// sight, the caret there or not: after a title's words. Nil on a page
    /// with no name yet, whose mark is all it has.
    static func hiddenMark(in raw: String) -> NSRange? {
        guard raw.contains("^page-"), let mark = marker(in: raw), !BlockModel.isBlank(words(of: raw).text) else { return nil }
        return mark
    }

    private static func indent(of raw: String) -> String { String(raw.prefix { $0 == " " || $0 == "\t" }) }

    /// A page id `text` does not use yet.
    static func freshId(in text: NSString) -> String {
        while true {
            let id = EmbedSyntax.newPageId()
            if text.range(of: "^" + id, options: .literal).location == NSNotFound { return id }
        }
    }

    // MARK: Pages in a note

    /// Every page of `text`, outer and nested, top to bottom.
    static func all(in text: NSString, skipping protected: (frontmatter: NSRange?, fences: [NSRange])? = nil) -> [Page] {
        // Most notes have none: one search, no walk.
        guard text.range(of: "^page-", options: .literal).location != NSNotFound else { return [] }
        let protected = protected ?? BlockModel.protectedRanges(text)
        let verbatim = protected.fences + [protected.frontmatter].compactMap { $0 }
        var pages: [Page] = []
        var at = 0
        while at < text.length {
            let mark = text.range(of: "^page-", options: .literal, range: NSRange(location: at, length: text.length - at))
            guard mark.location != NSNotFound else { break }
            let line = text.lineRange(for: mark)
            at = NSMaxRange(line)
            guard isTitle(line, in: text),
                  !verbatim.contains(where: { NSLocationInRange(line.location, $0) }) else { continue }
            pages.append(Page(line: line, block: BlockModel.block(at: line, in: text, fences: protected.fences)))
        }
        return pages
    }

    /// The pages drawn as cards: not the one being read (`zoom` starts in
    /// it), nor one inside another card.
    static func closed(_ pages: [Page], zoom: NSRange?) -> [Page] {
        var shown: [Page] = []
        for page in pages where !isOpen(page, zoom: zoom) {
            if let outer = shown.last, NSMaxRange(outer.block) > page.line.location { continue }
            shown.append(page)
        }
        return shown
    }

    /// The innermost page whose card stands for the text at `location`: what
    /// a link or a search hit into it opens.
    static func hiding(_ location: Int, pages: [Page], zoom: NSRange?) -> Page? {
        pages.last { NSLocationInRange(location, $0.block) && !isOpen($0, zoom: zoom) }
    }

    private static func isOpen(_ page: Page, zoom: NSRange?) -> Bool {
        zoom.map { NSLocationInRange($0.location, page.block) } ?? false
    }

    // MARK: The caret around cards

    /// Where a caret put at `caret` stands: outside every card, past the one
    /// it landed in, going the way it was going from `old` (the other way
    /// when nothing is there). `bounds` is what the editor shows.
    static func stepped(_ caret: Int, from old: Int, over cards: [Page], within bounds: NSRange, in text: NSString) -> Int {
        guard card(at: caret, among: cards, in: text) != nil else { return caret }
        let forward = caret >= old
        return outside(caret, forward: forward, cards, bounds, text) ?? outside(caret, forward: !forward, cards, bounds, text) ?? caret
    }

    /// `range` with every card it touches taken whole.
    static func widened(_ range: NSRange, over cards: [Page]) -> NSRange {
        guard range.length > 0 else { return range }
        return cards.reduce(range) { NSIntersectionRange($0, $1.block).length > 0 ? NSUnionRange($0, $1.block) : $0 }
    }

    /// The card a Backspace at the start of a line's words, or a Delete at
    /// their end, would join text into: it is selected instead.
    static func beside(_ caret: Int, forward: Bool, among cards: [Page], in text: NSString) -> Page? {
        guard !cards.isEmpty else { return nil }
        let line = BlockModel.line(at: caret, in: text)
        let content = ImageAtoms.content(of: line, in: text)
        let raw = text.substring(with: content)
        if forward {
            let end = content.location + (BlockIds.hiddenTail(raw)?.start ?? content.length)
            guard caret >= end else { return nil }
            var next = NSMaxRange(line)
            if let gap = breakLine(at: next, in: text) { next = NSMaxRange(gap) }
            return cards.first { $0.line.location == next }
        }
        let indent = raw.prefix { $0 == " " || $0 == "\t" }
        let marker = raw.dropFirst(indent.count).range(of: BlockOps.markerPattern, options: .regularExpression).map { raw[$0].utf16.count } ?? 0
        guard caret <= line.location + indent.utf16.count + marker else { return nil }
        var above = line.location
        if above > 0, let gap = breakLine(at: above - 1, in: text) { above = gap.location }
        return cards.first { NSMaxRange($0.block) == above }
    }

    /// The card whose hidden text holds a caret at `caret`.
    static func card(at caret: Int, among cards: [Page], in text: NSString) -> Page? {
        cards.first { caret >= $0.block.location && caret <= NSMaxRange(ImageAtoms.content(of: $0.block, in: text)) }
    }

    /// The first place beyond the cards at `caret`, one way; nil at the edge.
    private static func outside(_ caret: Int, forward: Bool, _ cards: [Page], _ bounds: NSRange, _ text: NSString) -> Int? {
        var at = caret
        while let card = card(at: at, among: cards, in: text) {
            if forward {
                guard NSMaxRange(card.block) > NSMaxRange(ImageAtoms.content(of: card.block, in: text)) else { return nil }
                at = NSMaxRange(card.block)
                if let gap = breakLine(at: at, in: text) { at = NSMaxRange(gap) }
            } else {
                guard card.block.location > bounds.location else { return nil }
                at = card.block.location - 1
                if let gap = breakLine(at: at, in: text), gap.location > bounds.location { at = gap.location - 1 }
            }
            // The end of a zoom is already the next block's line.
            guard at >= bounds.location, at < NSMaxRange(bounds) || at == text.length else { return nil }
        }
        return at
    }

    /// The line at `location` when it is only the gap between two blocks.
    private static func breakLine(at location: Int, in text: NSString) -> NSRange? {
        guard location < text.length else { return nil }
        let line = text.lineRange(for: NSRange(location: location, length: 0))
        return BlockGaps.isBlank(text, line) && BlockGaps.isBreak(line, in: text) ? line : nil
    }

    // MARK: What a card shows

    /// One line of the page in miniature (page-block-plugin.ts pageSkeleton).
    struct Row: Equatable {
        enum Kind { case heading, text, bullet, ordered, task, done, quote, page }
        let kind: Kind
        let depth: Int
        /// The row as a reader sees it.
        let text: String
        /// The share of the line its text fills, 0.3 to 1.
        var width: Double { (min(1, max(0.3, Double(text.count) / 36)) * 100).rounded() / 100 }
    }

    /// How many rows the glyph draws, and how many of them the card spells out.
    static let glyphRows = 6, excerptRows = 4

    /// The page's first blocks as rows: headings, list items at their depth,
    /// a nested page as one row, a code fence as one, a table cell by cell.
    static func rows(of page: Page, in text: NSString, fences: [NSRange]) -> [Row] {
        var rows: [Row] = []
        var parents: [Int] = []
        var at = NSMaxRange(page.line)
        while at < NSMaxRange(page.block), rows.count < glyphRows {
            let line = text.lineRange(for: NSRange(location: at, length: 0))
            at = NSMaxRange(line)
            let raw = text.substring(with: ImageAtoms.content(of: line, in: text))
            guard !BlockModel.isBlank(raw), BlockIds.hiddenTail(raw)?.idOnly != true else { continue }
            let width = BlockModel.width(of: raw)
            while let parent = parents.last, parent >= width { parents.removeLast() }
            let depth = parents.count
            if let fence = fences.first(where: { NSLocationInRange(line.location, $0) }) {
                let code = text.substring(with: fence).components(separatedBy: "\n").dropFirst().prefix { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
                rows.append(Row(kind: .text, depth: depth, text: EmbedSyntax.plain(code.prefix(excerptRows).joined(separator: " "))))
                at = NSMaxRange(fence)
                continue
            }
            if let table = EditorSyntax.table(text, line) {
                if table.row != 1 {
                    let cells = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t|")).components(separatedBy: "|").map(EmbedSyntax.plain)
                    rows += cells.filter { !$0.isEmpty }.map { Row(kind: .text, depth: depth, text: $0) }
                }
                continue
            }
            guard let row = row(raw, depth: depth) else { continue }
            rows.append(row)
            if row.kind == .page { at = NSMaxRange(BlockModel.block(at: line, in: text, fences: fences)) }
            else if BlockModel.isItem(raw) { parents.append(width) }
        }
        return Array(rows.prefix(glyphRows))
    }

    /// The card's one-line reading for VoiceOver: the start of what the page
    /// says (`EmbedSyntax.pagePreview` keeps 140 characters, so 40 lines do).
    static func preview(of page: Page, in text: NSString) -> String {
        let end = min(NSMaxRange(page.block), NSMaxRange(page.line) + 4_000)
        let under = text.substring(with: NSRange(location: NSMaxRange(page.line), length: end - NSMaxRange(page.line)))
        return EmbedSyntax.pagePreview(Array(under.components(separatedBy: "\n").filter { !BlockModel.isBlank($0) }.prefix(40)))
    }

    private static func row(_ raw: String, depth: Int) -> Row? {
        var words = raw.trimmingCharacters(in: .whitespaces)
        var kind = Row.Kind.text
        while words.hasPrefix(">") {
            words = words.dropFirst().trimmingCharacters(in: .whitespaces)
            kind = .quote
        }
        // A rule, or an empty quote line, has nothing to say.
        guard !words.isEmpty, words.range(of: rule, options: .regularExpression) == nil else { return nil }
        if EmbedSyntax.pageId(words) != nil {
            kind = .page
        } else if words.range(of: #"^[-*+] \#(TaskMarks.box) "#, options: .regularExpression) != nil {
            kind = words.dropFirst(3).first.map { "xX".contains($0) } == true ? .done : .task
        } else if BlockModel.isItem(words + " ") {
            kind = words.first?.isNumber == true ? .ordered : .bullet
        } else if BlockModel.isHeading(words) {
            kind = .heading
            words = String(words.drop { $0 == "#" })
        }
        let whole = words as NSString
        if let pictures = ImageAtoms.pictureLine(NSRange(location: 0, length: whole.length), in: whole) {
            words = (pictures[0].source.removingPercentEncoding ?? pictures[0].source).components(separatedBy: "/").last ?? ""
        }
        return Row(kind: kind, depth: depth, text: EmbedSyntax.pageTitle(words))
    }

    // MARK: Copies

    /// `markdown` as its copy in the same note: a page's copy is a page of
    /// its own (a fresh id) and every other line id stays with the original,
    /// so a link keeps one target. Code is copied as it is.
    static func copied(_ markdown: String, in text: NSString) -> String {
        guard markdown.contains("^") else { return markdown }
        var fenced = false
        return markdown.components(separatedBy: "\n").compactMap { line -> String? in
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { fenced.toggle(); return line }
            guard !fenced else { return line }
            if let tail = marker(in: line) {
                return (line as NSString).replacingCharacters(in: tail, with: (line as NSString).substring(with: tail).prefix { $0 != "^" } + "^" + freshId(in: text))
            }
            guard let tail = BlockIds.hiddenTail(line) else { return line }
            return tail.idOnly ? nil : (line as NSString).substring(to: tail.start)
        }.joined(separator: "\n")
    }
}
