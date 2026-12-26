import Foundation

/// A stretch of a note's text, in UTF-16 units.
struct TextSpan {
    var from: Int
    var to: Int
    /// What is read in its place.
    var text: [UInt16] = []
}

/// A note's words without its markup (packages/core/src/markdown/plain-text.ts).
struct PlainText {
    private let body: [UInt16]
    private let cuts: [TextSpan]
    private let cutReach: [Int]
    /// Code, whose backslashes and brackets are words.
    private let literals: [TextSpan]
    private let literalReach: [Int]

    init(_ body: [UInt16], cuts: [TextSpan], literals: [TextSpan]) {
        self.body = body
        (self.cuts, cutReach) = Self.sorted(cuts)
        (self.literals, literalReach) = Self.sorted(literals)
    }

    /// By start, ties in the order given, with the furthest end so far.
    private static func sorted(_ spans: [TextSpan]) -> ([TextSpan], [Int]) {
        let order = spans.indices.sorted { spans[$0].from != spans[$1].from ? spans[$0].from < spans[$1].from : $0 < $1 }
        var furthest = -1
        let sorted = order.map { spans[$0] }
        return (sorted, sorted.map { furthest = max(furthest, $0.to); return furthest })
    }

    private static func firstReaching(_ reach: [Int], _ pos: Int) -> Int {
        var low = 0, high = reach.count
        while low < high {
            let mid = (low + high) / 2
            if reach[mid] <= pos { low = mid + 1 } else { high = mid }
        }
        return low
    }

    func callAsFunction(_ start: Int, _ end: Int) -> [UInt16] {
        var kept: [UInt16] = []
        var pos = start
        for cut in cuts[Self.firstReaching(cutReach, start)...] {
            if cut.to <= start { continue }
            if cut.from >= end { break }
            let cutFrom = max(start, cut.from)
            if cutFrom > pos { append(pos, cutFrom, &kept) }
            let cutTo = min(end, cut.to)
            if cutTo > pos {
                kept += cut.text
                pos = cutTo
            }
        }
        if pos < end { append(pos, end, &kept) }
        return TextRules.collapse(kept)
    }

    func string(_ start: Int, _ end: Int) -> String { TextRules.string(self(start, end)) }

    private func append(_ from: Int, _ to: Int, _ kept: inout [UInt16]) {
        var cursor = from
        for literal in literals[Self.firstReaching(literalReach, from)...] {
            if literal.to <= cursor { continue }
            if literal.from >= to { break }
            let literalFrom = max(cursor, literal.from), literalTo = min(to, literal.to)
            if cursor < literalFrom { Self.render(body[cursor..<literalFrom], &kept) }
            kept += body[literalFrom..<literalTo]
            cursor = literalTo
        }
        if cursor < to { Self.render(body[cursor..<to], &kept) }
    }

    /// `[[a|b]]` as its words, escapes as their character.
    private static func render(_ text: ArraySlice<UInt16>, _ kept: inout [UInt16]) {
        var result: [UInt16]?
        if text.contains(91) {
            var links: [UInt16] = []
            var i = text.startIndex
            while i < text.endIndex {
                if text[i] == 91, i + 1 < text.endIndex, text[i + 1] == 91 {
                    var j = i + 2
                    while j < text.endIndex, text[j] != 93, text[j] != 10 { j += 1 }
                    if j + 1 < text.endIndex, text[j] == 93, text[j + 1] == 93 {
                        links += text[(i + 2)..<j].map { $0 == 124 ? 32 : $0 }
                        i = j + 2
                        continue
                    }
                }
                links.append(text[i])
                i += 1
            }
            result = links
        }
        if text.contains(92) {
            kept += TextRules.unescape(result.map { $0[...] } ?? text)
        } else if let result {
            kept += result
        } else {
            kept += text
        }
    }
}

extension PlainText {
    /// What a reader does not see of `node`, or sees as a space.
    static func markup(_ node: MarkdownNode) -> TextSpan? {
        if node.kind.isMark || node.kind == .url || node.kind == .codeInfo || node.kind == .taskMarker {
            return TextSpan(from: node.from, to: node.to)
        }
        if node.kind == .horizontalRule || node.kind == .tableDelimiter { return TextSpan(from: node.from, to: node.to, text: [32]) }
        return nil
    }

    /// The target of `[[target|shown]]`, when it shows something else.
    static func hiddenHalf(_ link: MarkdownNode, _ body: [UInt16]) -> [TextSpan] {
        let inner = body[(link.from + 2)..<(link.to - 2)]
        guard let pipe = inner.firstIndex(of: 124),
              !TextRules.unescape(TextRules.trim(TextRules.string(inner[(pipe + 1)...]))).isEmpty else { return [] }
        return [TextSpan(from: link.from, to: pipe + 1), TextSpan(from: link.to - 2, to: link.to)]
    }
}

/// `^block-id` at the end of a line, with the space before it: never shown
/// (`blockIdSpans`, packages/core/src/markdown/block-ids.ts).
enum BlockIDs {
    static func spans(_ body: [UInt16]) -> [TextSpan] {
        guard body.contains(94) else { return [] }
        var spans: [TextSpan] = []
        var fence: (unit: UInt16, count: Int)?
        var start = 0
        while start <= body.count {
            let end = body[start...].firstIndex(of: 10) ?? body.count
            if let open = fence {
                var i = start
                while i < end, Unit.isWhite(Int(body[i])) { i += 1 }
                if i + open.count <= end, body[i..<(i + open.count)].allSatisfy({ $0 == open.unit }) { fence = nil }
            } else if let open = fenceMark(body, start, end) {
                fence = open
            } else if let tail = hiddenTail(body, start, end) {
                spans.append(tail)
            }
            start = end + 1
        }
        return spans
    }

    private static func fenceMark(_ body: [UInt16], _ start: Int, _ end: Int) -> (UInt16, Int)? {
        var i = start
        while i < end, i < start + 3, body[i] == 32 { i += 1 }
        guard i < end, body[i] == 96 || body[i] == 126 else { return nil }
        var j = i
        while j < end, body[j] == body[i] { j += 1 }
        return j - i >= 3 ? (body[i], j - i) : nil
    }

    private static func hiddenTail(_ body: [UInt16], _ start: Int, _ end: Int) -> TextSpan? {
        var i = end
        while i > start, body[i - 1] == 32 || body[i - 1] == 9 { i -= 1 }
        let last = i
        while i > start, Unit.isAsciiLetter(Int(body[i - 1])) || Unit.isDigit(Int(body[i - 1])) || body[i - 1] == 45 { i -= 1 }
        guard last - i >= 4, i > start, body[i - 1] == 94 else { return nil }
        i -= 1
        guard i == start || body[i - 1] == 32 || body[i - 1] == 9 else { return nil }
        while i > start, Unit.isWhite(Int(body[i - 1])) { i -= 1 }
        return TextSpan(from: i, to: end)
    }
}
