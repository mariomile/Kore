import Foundation

/// Pages inside a note (Tauri's sub pages: core sub-page.ts,
/// page-block-plugin.ts, page-block-commands.ts): a bullet whose first line
/// ends in a hidden `^page-…` id. It stays in the note with the lines under
/// it; a closed page reads as one card. One is open full size, as the zoomed
/// block, or where it is, under its title, as an open fold.
///
/// Foundation only, no view or layout calls: text in, ranges and edits out.
/// `EmbedSyntax` reads a line's page id and its title.
enum PageBlocks {
    struct Page: Equatable {
        /// `page-…`, what it is remembered by.
        let id: String
        /// The page's own line, its newline included.
        let line: NSRange
        /// That line and every line under it.
        let block: NSRange
        /// It is open where it is, on an app that draws its title as a card too.
        var isOpen = false

        /// What its card stands for: all of it, or its own line while it is open.
        var card: NSRange { isOpen ? line : block }

        /// The lines under it.
        var body: NSRange { NSRange(location: NSMaxRange(line), length: NSMaxRange(block) - NSMaxRange(line)) }

        /// It folds as a heading does, but starts closed. (Nothing under it,
        /// nothing to open where it is.)
        var fold: FoldSection? { body.length > 0 ? FoldSection(line: line, body: body, key: id, startsFolded: true) : nil }
    }

    /// The pages open now. What is read full size is one of them, and so is
    /// all that holds it.
    struct Open {
        /// Where the block being read full size stands.
        var zoom: NSRange?
        /// The ids of the pages open where they are.
        var inPlace: Set<String> = []

        /// Open where it is; with nothing under it, there is nothing to open.
        fileprivate func showsInPlace(_ page: Page) -> Bool { page.body.length > 0 && inPlace.contains(page.id) }

        /// Read full size, or around what is.
        fileprivate func isRead(_ page: Page) -> Bool { zoom.map { NSLocationInRange($0.location, page.block) } == true }

        func contains(_ page: Page) -> Bool { showsInPlace(page) || isRead(page) }
    }

    // MARK: Pages in a note

    /// Whether `line` is a page's own line.
    static func isTitle(_ line: NSRange, in text: NSString) -> Bool { id(of: line, in: text) != nil }

    private static func id(of line: NSRange, in text: NSString) -> String? {
        // Asked of every line that is styled: most end here.
        guard text.range(of: "^page-", options: .literal, range: line).location != NSNotFound else { return nil }
        return EmbedSyntax.pageId(text.substring(with: ImageAtoms.content(of: line, in: text)))
    }

    /// Every page of `text`, outer and nested, top to bottom.
    static func all(in text: NSString, skipping protected: (frontmatter: NSRange?, fences: [NSRange])? = nil) -> [Page] {
        // Most notes have none: one search, no walk.
        guard text.range(of: "^page-", options: .literal).location != NSNotFound else { return [] }
        let protected = protected ?? BlockModel.protectedRanges(text)
        let verbatim = protected.fences + [protected.frontmatter].compactMap { $0 }
        let walks = LazyWalks()
        var pages: [Page] = []
        var at = 0
        while at < text.length {
            let mark = text.range(of: "^page-", options: .literal, range: NSRange(location: at, length: text.length - at))
            guard mark.location != NSNotFound else { break }
            let line = text.lineRange(for: mark)
            at = NSMaxRange(line)
            guard let id = id(of: line, in: text),
                  !verbatim.contains(where: { NSLocationInRange(line.location, $0) }) else { continue }
            pages.append(Page(id: id, line: line, block: BlockModel.block(at: line, in: text, fences: protected.fences, walks: walks)))
        }
        return pages
    }

    /// The pages drawn as cards: neither open nor inside another card.
    static func closed(_ pages: [Page], open: Open) -> [Page] { cards(pages, open: open).filter { !$0.isOpen } }

    /// The closed pages and the titles of those open where they are.
    static func cards(_ pages: [Page], open: Open) -> [Page] {
        var shown: [Page] = []
        for var page in pages where !open.isRead(page) {
            if let outer = shown.last, NSMaxRange(outer.card) > page.line.location { continue }
            page.isOpen = open.showsInPlace(page)
            shown.append(page)
        }
        return shown
    }

    /// The innermost closed page around the text at `location`: what a link or
    /// a search hit into it opens.
    static func hiding(_ location: Int, pages: [Page], open: Open) -> Page? {
        pages.last { NSLocationInRange(location, $0.block) && !open.contains($0) }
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

    /// `range` with every page whose card it touches taken whole: no title
    /// goes without its lines.
    static func widened(_ range: NSRange, over cards: [Page]) -> NSRange {
        guard range.length > 0 else { return range }
        return cards.reduce(range) { NSIntersectionRange($0, $1.card).length > 0 ? NSUnionRange($0, $1.block) : $0 }
    }

    /// The card a Backspace at the start of a line's words, or a Delete at
    /// their end, would join text into: its page is selected instead.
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
        return cards.first { !$0.isOpen && NSMaxRange($0.block) == above }
    }

    /// The card whose hidden text holds a caret at `caret`.
    static func card(at caret: Int, among cards: [Page], in text: NSString) -> Page? {
        cards.first { caret >= $0.card.location && caret <= NSMaxRange(ImageAtoms.content(of: $0.card, in: text)) }
    }

    /// The first place beyond the cards at `caret`, one way; nil at the edge.
    private static func outside(_ caret: Int, forward: Bool, _ cards: [Page], _ bounds: NSRange, _ text: NSString) -> Int? {
        var at = caret
        while let page = card(at: at, among: cards, in: text) {
            if forward {
                guard NSMaxRange(page.card) > NSMaxRange(ImageAtoms.content(of: page.card, in: text)) else { return nil }
                at = NSMaxRange(page.card)
                if let gap = breakLine(at: at, in: text) { at = NSMaxRange(gap) }
            } else {
                guard page.block.location > bounds.location else { return nil }
                at = page.block.location - 1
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
        guard !words.isEmpty, !EditorSyntax.isRule(words) else { return nil }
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

extension FoldSection {
    /// A page open or closed where it is (`PageBlocks.Page.fold`).
    var isPage: Bool { key.hasPrefix("page-") }
}
