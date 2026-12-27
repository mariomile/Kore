import Foundation

/// Blocks into a page and a page back into a block: the edits of `/page`,
/// ⌥⌘P and Turn into on both apps (page-block-commands.ts, and Craft's Group
/// and Ungroup for several blocks).
extension PageBlocks {
    enum Toggle: Equatable {
        case edit(range: NSRange, replacement: String)
        /// Why the block stays as it is, in words for the person.
        case refused(String)
    }

    static let notAPage = "This block cannot be a page."
    static let linkedLine = "Other notes link to this line, so it stays a block."

    /// The line that names the block around `location`: the list item an
    /// indented paragraph belongs to, else the line itself. (A heading set in
    /// under an item has a section of its own.)
    static func ownLine(at location: Int, in text: NSString) -> NSRange {
        let line = BlockModel.line(at: location, in: text)
        let raw = text.substring(with: line)
        let width = BlockModel.width(of: raw)
        guard width > 0, !BlockModel.isItem(raw), !BlockModel.isBlank(raw), NoteLine(line, in: text).heading == nil else { return line }
        var above = line
        while above.location > 0 {
            above = text.lineRange(for: NSRange(location: above.location - 1, length: 0))
            let words = text.substring(with: above)
            if BlockModel.isBlank(words) || BlockModel.width(of: words) >= width { continue }
            return BlockModel.isItem(words) ? above : line
        }
        return line
    }

    /// Page on `picked`, the blocks selected: one page of them all, or with
    /// fewer than two, one of the block around `location`, or a page turned
    /// back (`toggled`). A heading alone takes its section with it, and one
    /// that is folded what it hides (`hidden`, the lines out of sight). The
    /// note keeps its `title`.
    static func turned(_ picked: [NSRange], at location: Int, hidden: [NSRange] = [], title: NSRange? = nil, in text: NSString) -> Toggle {
        var blocks = picked.filter { $0.location != title?.location }
        if blocks.count < 2 {
            let line = ownLine(at: blocks.first?.location ?? location, in: text), protected = BlockModel.protectedRanges(text)
            guard line.location != title?.location else { return .refused(notAPage) }
            let isHeading = NoteLine(line, in: text).heading != nil && !isTitle(line, in: text)
                && !(protected.fences + [protected.frontmatter].compactMap { $0 }).contains { NSLocationInRange(line.location, $0) }
            guard isHeading else { return toggled(at: line.location, in: text) }
            blocks = [BlockModel.trimmed(BlockModel.branch(at: line, in: text, fences: protected.fences), in: text)]
        } else {
            blocks = blocks.map { block in
                let under = NSMaxRange(BlockModel.line(at: block.location, in: text))
                return hidden.first { $0.location == under }.map { BlockModel.trimmed(NSUnionRange(block, $0), in: text) } ?? block
            }
        }
        return gathered(blocks, in: text).map { .edit(range: $0.range, replacement: $0.replacement) } ?? .refused(notAPage)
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
            if !isInList(line, in: text), let edit = unpaged(line, into: "", in: text) { return .edit(range: edit.range, replacement: edit.replacement) }
            return .edit(range: NSRange(location: content.location + tail.location, length: tail.length), replacement: "")
        }
        let protected = BlockModel.protectedRanges(text)
        guard protected.frontmatter.map({ NSLocationInRange(line.location, $0) }) != true,
              BlockModel.atom(at: line, in: text, fences: protected.fences) == nil else { return .refused(notAPage) }
        guard tail != nil || BlockIds.id(of: raw) == nil else { return .refused(linkedLine) }
        guard !EditorSyntax.isRule(raw.trimmingCharacters(in: .whitespaces)) else { return .refused(notAPage) }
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

    /// The edit that makes the page on `line` a block with the marker `prefix`,
    /// at the depth it has: its id goes. An item keeps what the page held under
    /// it; of any other kind that comes out to its level, set apart where
    /// Markdown would run the two together. The same for a line that kept a
    /// page's id when it lost its marker; nil for every other line.
    static func unpaged(_ line: NSRange, into prefix: String, in text: NSString) -> BlockOps.Edit? {
        let content = ImageAtoms.content(of: line, in: text)
        guard let tail = marker(in: text.substring(with: content)), case let protected = BlockModel.protectedRanges(text),
              !(protected.fences + [protected.frontmatter].compactMap { $0 }).contains(where: { NSLocationInRange(line.location, $0) }) else { return nil }
        let title = text.substring(with: NSRange(location: content.location, length: tail.location)) as NSString
        let mark = BlockOps.retyped(NSRange(location: 0, length: title.length), prefix: prefix, keepIndent: true, in: title)
        let head = title.replacingCharacters(in: mark.range, with: mark.replacement)
        if BlockModel.isItem(prefix) { return (content, head) }

        let block = BlockModel.block(at: line, in: text, fences: protected.fences), depth = indent(of: head)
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
    /// place and the depth of the first. Nil with nothing selected.
    static func gathered(_ picked: [NSRange], in text: NSString) -> BlockOps.Edit? {
        let blocks = BlockOps.outermost(picked), fences = BlockModel.fences(in: text)
        guard !blocks.isEmpty else { return nil }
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
        var held = Held(title: title)
        for (block, gap) in zip(blocks, gaps) {
            var lines = BlockOps.lines(of: block, in: text).lines
            let isTitle = block == name?.block && name?.isLinked == false
            if isTitle { lines = Array(lines.dropFirst().drop { BlockModel.isBlank($0) }) }
            // A code block left open would take in what comes after the page.
            if let mark = lines.first.flatMap(BlockModel.fenceMark), fences.contains(block), !BlockModel.isClosed(block, in: text) { lines.append(mark) }
            held.add(lines, gap: gap, isTitle: isTitle)
        }

        let step = NoteLine(at: 0, in: title as NSString).item.map { UnderItem.lead(under: $0, at: depth) } ?? depth
        let page = [depth + title] + held.lines.map { BlockModel.isBlank($0) ? $0 : step + $0 }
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

    /// `edit`, one of those above, as it goes in: the numbered lists around it
    /// count again, and a card that ends the note has a line under it to go on
    /// writing on. With where the caret stands then, `caret(after:)`.
    /// `open`: the pages open now.
    static func landing(_ edit: BlockOps.Edit, open: Open, in text: NSString) -> (edit: BlockOps.Edit, caret: Int) {
        var after = text.replacingCharacters(in: edit.range, with: edit.replacement) as NSString, caret = caret(after: edit)
        var start = edit.range.location, end = start + (edit.replacement as NSString).length
        for (range, number) in BlockOps.renumbered(around: caret, in: after).reversed() {
            after = after.replacingCharacters(in: range, with: number) as NSString
            let gain = (number as NSString).length - range.length
            (start, end) = (min(start, range.location), max(end, NSMaxRange(range)) + gain)
            if range.location < caret { caret += gain }
        }
        if end == after.length, !after.hasSuffix("\n"), card(at: caret, among: closed(all(in: after), open: open), in: after) != nil {
            after = after.appending("\n") as NSString
            end += 1
        }
        let written = after.substring(with: NSRange(location: start, length: end - start))
        return ((NSRange(location: start, length: text.length - (after.length - end) - start), written), caret)
    }

    /// Whether `edits` reach the title of the page being read (`zoom`), which
    /// has to close first: it may be no page after them.
    static func touchesOpen(_ zoom: NSRange?, _ edits: [BlockOps.Edit], in text: NSString) -> Bool {
        guard let zoom, case let title = BlockModel.line(at: zoom.location, in: text), isTitle(title, in: text) else { return false }
        return edits.contains { $0.range.location < NSMaxRange(title) }
    }

    /// The lines a page made of several blocks holds, put in block by block.
    private struct Held {
        let title: String
        private(set) var lines: [String] = []
        private var last: (head: String, width: Int)?
        /// The title's own words stood between the last block and the next one.
        private var isTitleOver = false

        init(title: String) { self.title = title }

        /// One more block, or what the title's block held (`isTitle`). `gap`:
        /// the blank lines over it as it stood, nil with another block between.
        mutating func add(_ block: [String], gap: Int?, isTitle: Bool) {
            isTitleOver = isTitleOver || isTitle
            guard let width = block.first.map(BlockModel.width) else { return }
            let block = BlockOps.unindented(block)
            lines += Array(repeating: "", count: blanks(over: block[0], width: width, gap: gap)) + block
            (last, isTitleOver) = ((block[0], width), false)
        }

        private func blanks(over head: String, width: Int, gap: Int?) -> Int {
            guard let last else { return BlockGaps.joins(head, to: title) ? 1 : 0 }
            if let gap, !isTitleOver {
                return gap == 0 && width != last.width && BlockGaps.joins(head, to: lines[lines.count - 1]) ? 1 : gap
            }
            return BlockModel.isHeading(last.head) || !isTitleOver && BlockModel.isItem(last.head) && BlockModel.isItem(head) ? 0 : 1
        }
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
    static func marker(in raw: String) -> NSRange? {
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
}
