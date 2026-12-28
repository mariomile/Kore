import Foundation

/// One sentence of a note as a reader sees it, and where the file holds it.
struct NoteSentence: Equatable, Sendable {
    /// UTF-16 offsets in the file.
    let from: Int
    let to: Int
    /// Copied from the note, without its markup.
    let text: String
    let isHeading: Bool
}

/// The sentences of a note, for a page that quotes them. Code, comments and
/// embeds are not sentences; a table row is one, and so is a list item that
/// ends without a full stop.
enum NoteSentences {
    static func read(_ units: [UInt16], from start: Int) -> [NoteSentence] {
        var reader = Reader(Array(units[start...]))
        for node in MarkdownNode.parse(reader.body).children { reader.visit(node) }
        return reader.sentences(offset: start)
    }

    private struct Block {
        let from: Int
        let to: Int
        var isHeading = false
        var isRow = false
    }

    private struct Reader {
        let body: [UInt16]
        private var blocks: [Block] = []
        private var cuts: [TextSpan] = []
        private var literals: [TextSpan] = []
        /// Links and code, which no sentence ends inside of.
        private var whole: [TextSpan] = []

        init(_ body: [UInt16]) { self.body = body }

        mutating func visit(_ node: MarkdownNode) {
            let span = TextSpan(from: node.from, to: node.to)
            switch node.kind {
            case .fencedCode, .codeBlock, .htmlBlock, .commentBlock, .linkReference, .blockMath, .processingInstructionBlock: return
            case .paragraph, .task: blocks.append(Block(from: node.from, to: node.to))
            case .tableHeader, .tableRow: blocks.append(Block(from: node.from, to: node.to, isRow: true))
            case .inlineCode:
                literals.append(span)
                whole.append(span)
            case .wikiEmbed, .image, .comment, .htmlTag:
                cuts.append(span)
                return
            case .link, .wikilink, .autolink: whole.append(span)
            default: break
            }
            if node.kind.headingLevel != nil { blocks.append(Block(from: node.from, to: node.to, isHeading: true)) }
            if let cut = PlainText.markup(node) { cuts.append(cut) }
            if node.kind == .wikilink { cuts += PlainText.hiddenHalf(node, body) }
            for child in node.children { visit(child) }
        }

        func sentences(offset: Int) -> [NoteSentence] {
            let plain = PlainText(body, cuts: cuts + BlockIDs.spans(body), literals: literals)
            let whole = whole.sorted { $0.from < $1.from }
            var found: [NoteSentence] = []
            var next = 0
            for block in blocks {
                var from = block.from
                func close(_ to: Int) {
                    defer { from = to }
                    while from < to, Unit.isWhite(Int(body[from])) { from += 1 }
                    let text = plain.string(from, to)
                    if !text.isEmpty { found.append(NoteSentence(from: from + offset, to: to + offset, text: text, isHeading: block.isHeading)) }
                }
                if !block.isRow {
                    var i = block.from
                    while next < whole.count, whole[next].to <= i { next += 1 }
                    var link = next
                    while i < block.to {
                        while link < whole.count, whole[link].to <= i { link += 1 }
                        if link < whole.count, whole[link].from <= i { i = whole[link].to; continue }
                        if endsSentence(at: i, from: from, to: block.to) { close(i + 1) }
                        i += 1
                    }
                }
                close(block.to)
            }
            return found
        }

        /// Does a sentence end with the unit at `i`?
        private func endsSentence(at i: Int, from: Int, to end: Int) -> Bool {
            if body[i] == 10 { return !isWrapped(at: i, from: from, to: end) }
            guard [46, 33, 63, 8230].contains(body[i]), i + 1 < end, Unit.isWhite(Int(body[i + 1])) else { return false }
            var next = i + 1
            while next < end, Unit.isWhite(Int(body[next])) { next += 1 }
            guard next < end, !Self.isLowercase(body[next]) else { return false }
            guard body[i] == 46 else { return true }
            var word = i
            while word > from, Unit.isLetterOrNumber(Int(body[word - 1])) { word -= 1 }
            let before = TextRules.string(body[word..<i]).lowercased()
            // An initial (`J. Smith`), a list's `1.` or a title is no ending.
            return before.count != 1 && !Self.short.contains(before)
        }

        /// A line broken only to fit an editor's width: long, unfinished, and
        /// going on in lowercase. Kore shows any other line as its own.
        private func isWrapped(at newline: Int, from: Int, to end: Int) -> Bool {
            let line = (body[from..<newline].lastIndex(of: 10) ?? from - 1) + 1
            var next = newline + 1
            while next < end, body[next] == 32 || body[next] == 9 { next += 1 }
            return newline - line >= 55 && next < end && Self.isLowercase(body[next])
        }

        private static func isLowercase(_ unit: UInt16) -> Bool {
            Unicode.Scalar(UInt32(unit))?.properties.generalCategory == .lowercaseLetter
        }

        private static let short: Set<String> = [
            "dr", "mr", "mrs", "ms", "prof", "sr", "jr", "st", "vs", "eg", "ie", "approx", "dept", "inc", "ltd",
            "sig", "sigra", "dott", "ssa", "ing", "avv", "arch", "geom", "rag", "es", "ecc", "pag", "art", "num", "tel",
        ]
    }
}
