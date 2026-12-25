import Foundation

extension BlockModel {
    /// The blocks a selection of words is over once it goes on past the end of
    /// the row it starts in; nil while it stays in one line, or in one table,
    /// code block or card. Blank lines, the properties, the title and the
    /// lines `isAside` says the page keeps out of sight are nobody's block.
    /// `page` is the block the page is zoomed into: its own line is that
    /// page's title.
    static func reached(by words: NSRange, in text: NSString, page: NSRange? = nil, fences: [NSRange]? = nil,
                        isAside: (_ line: NSRange) -> Bool = { _ in false }) -> [NSRange]? {
        let fences = fences ?? self.fences(in: text)
        let top = page.map { NSMaxRange(text.lineRange(for: NSRange(location: $0.location, length: 0))) } ?? firstBlock(in: text)
        let from = max(words.location, top), to = min(NSMaxRange(words), page.map(NSMaxRange) ?? text.length)
        guard from < to else { return nil }
        let blocks = blocks(in: NSRange(location: from, length: to - from), of: text) { line in
            isBlank(text.substring(with: line)) || isAside(line) ? nil : block(at: line, in: text, fences: fences)
        }
        guard let first = blocks.first else { return nil }
        if blocks.count > 1 { return blocks }
        // An item and the ones under it are one block of several rows.
        let row = text.lineRange(for: NSRange(location: first.location, length: 0))
        let staysWhole = whole(at: row, in: text, fences: fences) != nil
        return !staysWhole && NSMaxRange(first) > NSMaxRange(row) && to > NSMaxRange(row) ? blocks : nil
    }
}
