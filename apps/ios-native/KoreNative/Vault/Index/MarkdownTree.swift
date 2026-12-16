import Foundation

/// The markdown grammar Kore reads notes with on every platform, as a tree.
/// A port of `@lezer/markdown` with GFM and the additions of
/// `@meowdown/markdown` (wiki links, embeds, hashtags, highlight, math, bare
/// links), because a note has to mean the same on the iPhone and the Mac: a
/// link, a task or a heading the two read differently is a wrong backlink or
/// count. Offsets are UTF-16 units, as in JavaScript.
///
/// Structure follows the original function by function, so a change there can
/// be carried over by reading the two side by side.
struct MarkdownNode {
    enum Kind: UInt8 {
        case document, codeBlock, fencedCode, blockquote, horizontalRule, bulletList, orderedList, listItem
        case heading1, heading2, heading3, heading4, heading5, heading6, setextHeading1, setextHeading2
        case htmlBlock, linkReference, paragraph, commentBlock, processingInstructionBlock
        case escape, entity, hardBreak, emphasis, strongEmphasis, link, image, inlineCode, htmlTag, comment
        case processingInstruction, autolink
        case headerMark, quoteMark, listMark, linkMark, emphasisMark, codeMark, codeText, codeInfo
        case linkTitle, linkLabel, url
        case table, tableHeader, tableRow, tableCell, tableDelimiter, task, taskMarker
        case strikethrough, strikethroughMark, hashtag, wikiEmbed, wikiEmbedMark, wikilink, wikilinkMark
        case highlight, highlightMark, inlineMath, inlineMathMark, blockMath, blockMathMark

        /// Markup a reader never sees as text.
        var isMark: Bool {
            switch self {
            case .headerMark, .quoteMark, .listMark, .linkMark, .emphasisMark, .codeMark, .strikethroughMark,
                 .wikiEmbedMark, .wikilinkMark, .highlightMark, .inlineMathMark, .blockMathMark: true
            default: false
            }
        }

        var headingLevel: Int? {
            switch self {
            case .heading1, .setextHeading1: 1
            case .heading2, .setextHeading2: 2
            case .heading3: 3
            case .heading4: 4
            case .heading5: 5
            case .heading6: 6
            default: nil
            }
        }
    }

    var kind: Kind
    var from: Int
    var to: Int
    var children: [MarkdownNode] = []

    /// Blocks, and pieces of a line, nested deeper than this are plain text:
    /// every reader walks the tree by recursion, and a note must never be
    /// able to fill the stack.
    static let maxDepth = 100

    static func parse(_ body: [UInt16]) -> MarkdownNode {
        BlockParser(body).parse()
    }
}

/// JavaScript's character classes, on UTF-16 units.
enum Unit {
    @inline(__always) static func isSpace(_ c: Int) -> Bool { c == 32 || c == 9 || c == 10 || c == 13 }

    /// `\s`.
    static func isWhite(_ c: Int) -> Bool {
        if c < 128 { return c == 32 || (c >= 9 && c <= 13) }
        return c == 0xA0 || c == 0x1680 || (c >= 0x2000 && c <= 0x200A) || c == 0x2028 || c == 0x2029
            || c == 0x202F || c == 0x205F || c == 0x3000 || c == 0xFEFF
    }

    @inline(__always) static func isDigit(_ c: Int) -> Bool { c >= 48 && c <= 57 }
    @inline(__always) static func isAsciiLetter(_ c: Int) -> Bool { (c >= 65 && c <= 90) || (c >= 97 && c <= 122) }
    /// `\w`.
    @inline(__always) static func isWord(_ c: Int) -> Bool { isDigit(c) || isAsciiLetter(c) || c == 95 }

    /// `\p{L}` of one unit; half of a surrogate pair is no letter.
    static func isLetter(_ c: Int) -> Bool {
        if c < 128 { return isAsciiLetter(c) }
        return scalar(c)?.properties.generalCategory.isLetter ?? false
    }

    /// `\p{L}` or `\p{N}` of one unit.
    static func isLetterOrNumber(_ c: Int) -> Bool {
        if c < 128 { return isAsciiLetter(c) || isDigit(c) }
        guard let category = scalar(c)?.properties.generalCategory else { return false }
        return category.isLetter || category.isNumber
    }

    /// `\p{S}` or `\p{P}`.
    static func isPunctuation(_ c: Int) -> Bool {
        if c < 0 { return false }
        if c < 128 { return c > 32 && c < 127 && !isAsciiLetter(c) && !isDigit(c) }
        guard let category = scalar(c)?.properties.generalCategory else { return false }
        switch category {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation,
             .finalPunctuation, .otherPunctuation, .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
            return true
        default: return false
        }
    }

    private static func scalar(_ c: Int) -> Unicode.Scalar? { c < 0 ? nil : Unicode.Scalar(UInt32(c)) }
}

extension Unicode.GeneralCategory {
    var isLetter: Bool {
        switch self {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: false
        }
    }

    var isNumber: Bool { self == .decimalNumber || self == .letterNumber || self == .otherNumber }
}

/// A compiled pattern written for JavaScript, tested at one place of a text.
struct UnitPattern: @unchecked Sendable {
    /// JavaScript's `\s`, for a pattern that needs it exactly.
    static let space = #"[ \t\n\x0B\f\r   -     　﻿]"#
    static let notSpace = #"[^ \t\n\x0B\f\r   -     　﻿"#

    private let regex: NSRegularExpression

    init(_ pattern: String, _ options: NSRegularExpression.Options = []) {
        // Patterns are literals of this module.
        // swiftlint:disable:next force_try
        regex = try! NSRegularExpression(pattern: pattern, options: options)
    }

    /// Length of the match that starts at `index`, or nil.
    func length(in text: NSString, at index: Int) -> Int? {
        let range = NSRange(location: index, length: text.length - index)
        let found = regex.rangeOfFirstMatch(in: text as String, options: .anchored, range: range)
        return found.location == NSNotFound ? nil : found.length
    }

    func matches(_ text: NSString) -> Bool {
        regex.rangeOfFirstMatch(in: text as String, range: NSRange(location: 0, length: text.length)).location != NSNotFound
    }

    func all(_ text: NSString) -> [NSTextCheckingResult] {
        regex.matches(in: text as String, range: NSRange(location: 0, length: text.length))
    }

    func first(_ text: NSString) -> NSTextCheckingResult? {
        regex.firstMatch(in: text as String, range: NSRange(location: 0, length: text.length))
    }
}

extension NSString {
    convenience init(units: some Sequence<UInt16>) {
        let units = Array(units)
        self.init(characters: units, length: units.count)
    }
}

// MARK: - Blocks

private struct Line {
    var text: [UInt16] = []
    var baseIndent = 0
    var basePos = 0
    /// How many containers the line sits inside.
    var depth = 0
    var markers: [MarkdownNode] = []
    var pos = 0
    var indent = 0
    var next = -1

    var count: Int { text.count }
    @inline(__always) func char(_ i: Int) -> Int { i < text.count ? Int(text[i]) : -1 }

    mutating func forward() { if basePos > pos { forwardInner() } }

    mutating func forwardInner() {
        let new = skipSpace(basePos)
        indent = countIndent(new, pos, indent)
        pos = new
        next = new == text.count ? -1 : Int(text[new])
    }

    func skipSpace(_ from: Int) -> Int {
        var i = from
        while i < text.count, Unit.isSpace(Int(text[i])) { i += 1 }
        return i
    }

    func skipSpaceBack(_ from: Int, _ to: Int) -> Int {
        var i = from
        while i > to, Unit.isSpace(Int(text[i - 1])) { i -= 1 }
        return i
    }

    mutating func reset(_ new: [UInt16]) {
        text = new
        baseIndent = 0
        basePos = 0
        pos = 0
        indent = 0
        forwardInner()
        depth = 1
        markers.removeAll(keepingCapacity: true)
    }

    mutating func moveBase(_ to: Int) {
        basePos = to
        baseIndent = countIndent(to, pos, indent)
    }

    mutating func moveBaseColumn(_ column: Int) {
        baseIndent = column
        basePos = findColumn(column)
    }

    func countIndent(_ to: Int, _ from: Int = 0, _ start: Int = 0) -> Int {
        var indent = start
        var i = from
        while i < to {
            indent += char(i) == 9 ? 4 - indent % 4 : 1
            i += 1
        }
        return indent
    }

    func findColumn(_ goal: Int) -> Int {
        var i = 0
        var indent = 0
        while i < text.count, indent < goal {
            indent += text[i] == 9 ? 4 - indent % 4 : 1
            i += 1
        }
        return i
    }

    /// The line with its container markup blanked, so offsets still hold.
    func scrub() -> [UInt16] {
        if baseIndent == 0 { return text }
        return [UInt16](repeating: 32, count: basePos) + text[min(basePos, text.count)...]
    }
}

private struct Composite {
    var kind: MarkdownNode.Kind
    /// Indentation of a list item, marker character of a list.
    var value: Int
    var from: Int
    var end: Int
    var children: [MarkdownNode] = []

    func node(end: Int? = nil) -> MarkdownNode {
        MarkdownNode(kind: kind, from: from, to: max(end ?? self.end, children.last?.to ?? 0), children: children)
    }
}

private struct Leaf {
    var start: Int
    var content: [UInt16]
    var marks: [MarkdownNode] = []
    var reference: ReferenceParser?
    var table: TableParser?
    var isTask = false
}

private struct HTMLStyle {
    enum End { case pattern(UnitPattern), emptyLine }

    var open: UnitPattern
    var end: End
    var kind: MarkdownNode.Kind

    static let all: [HTMLStyle] = {
        let s = UnitPattern.space
        let attribute = "(" + s + "+[a-z:_][A-Za-z0-9_.-]*(?:" + s + "*=" + s + "*(?:" + UnitPattern.notSpace
            + #""'=<>`]+|'[^']*'|"[^"]*"))?)*"#
        return [
            HTMLStyle(open: UnitPattern("<(?:script|pre|style)(?:" + s + #"|>|\z)"#, .caseInsensitive),
                      end: .pattern(UnitPattern("</(?:script|pre|style)>", .caseInsensitive)), kind: .htmlBlock),
            HTMLStyle(open: UnitPattern("<!--"), end: .pattern(UnitPattern("-->")), kind: .commentBlock),
            HTMLStyle(open: UnitPattern(#"<\?"#), end: .pattern(UnitPattern(#"\?>"#)), kind: .processingInstructionBlock),
            HTMLStyle(open: UnitPattern("<![A-Z]"), end: .pattern(UnitPattern(">")), kind: .htmlBlock),
            HTMLStyle(open: UnitPattern(#"<!\[CDATA\["#), end: .pattern(UnitPattern(#"\]\]>"#)), kind: .htmlBlock),
            HTMLStyle(open: UnitPattern("</?(?:address|article|aside|base|basefont|blockquote|body|caption|center|col|colgroup|dd|details|dialog|dir|div|dl|dt|fieldset|figcaption|figure|footer|form|frame|frameset|h1|h2|h3|h4|h5|h6|head|header|hr|html|iframe|legend|li|link|main|menu|menuitem|nav|noframes|ol|optgroup|option|p|param|section|source|summary|table|tbody|td|tfoot|th|thead|title|tr|track|ul)(?:" + s + #"|/?>|\z)"#, .caseInsensitive),
                      end: .emptyLine, kind: .htmlBlock),
            HTMLStyle(open: UnitPattern("(?:</[a-z][A-Za-z0-9_-]*" + s + "*>|<[a-z][A-Za-z0-9_-]*" + attribute + s + "*>)" + s + #"*\z"#, .caseInsensitive),
                      end: .emptyLine, kind: .htmlBlock),
        ]
    }()
}

private final class BlockParser {
    private let source: [UInt16]
    private var line = Line()
    private var atEnd = false
    private var lineStart = 0
    private var lineEnd = 0
    private var stack: [Composite] = [Composite(kind: .document, value: 0, from: 0, end: 0)]

    init(_ source: [UInt16]) {
        self.source = source
        readLine()
    }

    func parse() -> MarkdownNode {
        while advance() {}
        while stack.count > 1 { finishContext() }
        return stack[0].node(end: lineStart)
    }

    /// One block. False once the text is over.
    private func advance() -> Bool {
        while true {
            var mark = 0
            while true {
                let next = line.depth < stack.count ? stack[stack.count - 1] : nil
                while mark < line.markers.count, next.map({ line.markers[mark].from < $0.end }) ?? true {
                    add(line.markers[mark])
                    mark += 1
                }
                if next == nil { break }
                finishContext()
            }
            if line.pos < line.count { break }
            if !nextLine() { return false }
        }
        containers: while true {
            if indentedCode() || blockMath() || fencedCode() { return true }
            if blockquote() { line.forward(); continue containers }
            if horizontalRule() { return true }
            if bulletList() || orderedList() { line.forward(); continue containers }
            if atxHeading() || htmlBlock() { return true }
            break
        }
        if line.pos == line.count { return nextLine() }

        var leaf = Leaf(start: lineStart + line.pos, content: Array(line.text[line.pos...]))
        if leaf.content[0] == 91 {
            leaf.reference = ReferenceParser(leaf)
            leaf.isTask = stack[stack.count - 1].kind == .listItem && leaf.content.count > 3 && leaf.content[2] == 93
                && [32, 120, 88].contains(leaf.content[1]) && [32, 9].contains(leaf.content[3])
        }
        if hasPipe(leaf.content, 0) { leaf.table = TableParser() }

        lines: while nextLine() {
            if line.pos == line.count { break }
            if line.indent < line.baseIndent + 4, endsLeaf(leaf) { break lines }
            if leaf.reference != nil {
                let finish = leaf.reference!.nextLine(leaf.content, line)
                if let finish { addReference(leaf, finish); return true }
            }
            if leaf.table != nil { tableLine(&leaf) }
            if setextHeading(leaf) { return true }
            leaf.content.append(10)
            leaf.content.append(contentsOf: line.scrub())
            leaf.marks.append(contentsOf: line.markers)
        }
        finishLeaf(leaf)
        return true
    }

    private func endsLeaf(_ leaf: Leaf) -> Bool {
        if atxSize() >= 0 || fenceEnd() >= 0 || line.next == 62 || bulletSize(breaking: true) >= 0
            || orderedSize(breaking: true) >= 0 || isRule(breaking: true) || htmlStyle(breaking: true) != nil {
            return true
        }
        if leaf.table == nil, hasPipe(line.text, line.basePos) {
            let next = peekLine()
            if isTableDelimiter(next, 0), rowCount(line.text, line.basePos) == rowCount(next, line.basePos) { return true }
        }
        return isMathFence()
    }

    private func finishLeaf(_ leaf: Leaf) {
        if let reference = leaf.reference, reference.finishes(leaf.content) {
            return addReference(leaf, leaf.content.count)
        }
        let end = leaf.start + leaf.content.count
        if let rows = leaf.table?.rows {
            return addLeaf(leaf, MarkdownNode(kind: .table, from: leaf.start, to: end, children: rows))
        }
        if leaf.isTask {
            let marker = MarkdownNode(kind: .taskMarker, from: leaf.start, to: leaf.start + 3)
            let inline = InlineParser.parse(Array(leaf.content[3...]), leaf.start + 3)
            return addLeaf(leaf, MarkdownNode(kind: .task, from: leaf.start, to: end, children: [marker] + inline))
        }
        addLeaf(leaf, MarkdownNode(kind: .paragraph, from: leaf.start, to: end,
                                   children: InlineParser.parse(leaf.content, leaf.start)))
    }

    private func addReference(_ leaf: Leaf, _ length: Int) {
        addLeaf(leaf, MarkdownNode(kind: .linkReference, from: leaf.start, to: leaf.start + length,
                                   children: leaf.reference?.elements ?? []))
    }

    // MARK: Lines

    private func nextLine() -> Bool {
        lineStart += line.count
        if lineEnd >= source.count {
            atEnd = true
            readLine()
            return false
        }
        lineStart += 1
        readLine()
        return true
    }

    private func scan(_ start: Int) -> (text: [UInt16], end: Int) {
        if start >= source.count { return ([], start) }
        var end = start
        while end < source.count, source[end] != 10 { end += 1 }
        return (Array(source[start..<end]), end)
    }

    private func peekLine() -> [UInt16] { scan(lineEnd + 1).text }

    private func readLine() {
        let (text, end) = scan(atEnd ? source.count : lineStart)
        lineEnd = end
        line.reset(text)
        while line.depth < stack.count {
            let inside = continues(line.depth)
            line.forward()
            if !inside { break }
            line.depth += 1
        }
    }

    /// Whether the line still sits in the container at `depth`.
    private func continues(_ depth: Int) -> Bool {
        let block = stack[depth]
        switch block.kind {
        case .blockquote:
            guard line.next == 62 else { return false }
            line.markers.append(MarkdownNode(kind: .quoteMark, from: lineStart + line.pos, to: lineStart + line.pos + 1))
            line.moveBase(line.pos + (Unit.isSpace(line.char(line.pos + 1)) ? 2 : 1))
            stack[depth].end = lineStart + line.count
            return true
        case .listItem:
            if line.indent < line.baseIndent + block.value, line.next > -1 { return false }
            line.moveBaseColumn(line.baseIndent + block.value)
            return true
        case .orderedList, .bulletList:
            if line.pos == line.count
                || (depth != stack.count - 1 && line.indent >= stack[depth + 1].value + line.baseIndent) { return true }
            if line.indent >= line.baseIndent + 4 { return false }
            let size = block.kind == .orderedList ? orderedSize(breaking: false) : bulletSize(breaking: false)
            return size > 0 && (block.kind != .bulletList || !isRule(breaking: false))
                && line.char(line.pos + size - 1) == block.value
        default:
            return true
        }
    }

    private var previousLineEnd: Int { atEnd ? lineStart : lineStart - 1 }

    // MARK: Containers

    private func open(_ kind: MarkdownNode.Kind, _ start: Int, _ value: Int = 0) {
        stack.append(Composite(kind: kind, value: value, from: lineStart + start, end: lineStart + line.count))
    }

    private var canNest: Bool { stack.count < MarkdownNode.maxDepth }

    private func add(_ node: MarkdownNode) { stack[stack.count - 1].children.append(node) }

    private func add(_ kind: MarkdownNode.Kind, _ from: Int, _ to: Int, _ children: [MarkdownNode] = []) {
        add(MarkdownNode(kind: kind, from: from, to: to, children: children))
    }

    private func addLeaf(_ leaf: Leaf, _ node: MarkdownNode) {
        var node = node
        node.children = injectMarks(node.children, leaf.marks)
        add(node)
    }

    private func finishContext() {
        let closed = stack.removeLast().node()
        add(closed)
    }

    private func isInside(_ kind: MarkdownNode.Kind) -> Bool { stack.contains { $0.kind == kind } }

    // MARK: Recognizers

    private func fenceEnd() -> Int {
        guard line.next == 96 || line.next == 126 else { return -1 }
        var pos = line.pos + 1
        while line.char(pos) == line.next { pos += 1 }
        if pos < line.pos + 3 { return -1 }
        if line.next == 96, line.text[pos...].contains(96) { return -1 }
        return pos
    }

    private func isRule(breaking: Bool) -> Bool {
        guard line.next == 42 || line.next == 45 || line.next == 95 else { return false }
        var count = 1
        for c in line.text[(line.pos + 1)...] {
            if Int(c) == line.next { count += 1 } else if !Unit.isSpace(Int(c)) { return false }
        }
        if breaking, line.next == 45, setextEnd() > -1, line.depth == stack.count { return false }
        return count >= 3
    }

    private func bulletSize(breaking: Bool) -> Int {
        guard line.next == 45 || line.next == 43 || line.next == 42,
              line.pos == line.count - 1 || Unit.isSpace(line.char(line.pos + 1)) else { return -1 }
        return !breaking || isInside(.bulletList) || line.skipSpace(line.pos + 2) < line.count ? 1 : -1
    }

    private func orderedSize(breaking: Bool) -> Int {
        var pos = line.pos
        var next = line.next
        while Unit.isDigit(next) {
            pos += 1
            if pos == line.count { return -1 }
            next = line.char(pos)
        }
        if pos == line.pos || pos > line.pos + 9 || (next != 46 && next != 41)
            || (pos < line.count - 1 && !Unit.isSpace(line.char(pos + 1)))
            || (breaking && !isInside(.orderedList)
                && (line.skipSpace(pos + 1) == line.count || pos > line.pos + 1 || line.next != 49)) {
            return -1
        }
        return pos + 1 - line.pos
    }

    private func atxSize() -> Int {
        guard line.next == 35 else { return -1 }
        var pos = line.pos + 1
        while line.char(pos) == 35 { pos += 1 }
        if pos < line.count, line.text[pos] != 32 { return -1 }
        let size = pos - line.pos
        return size > 6 ? -1 : size
    }

    private func setextEnd() -> Int {
        guard line.next == 45 || line.next == 61, line.indent < line.baseIndent + 4 else { return -1 }
        var pos = line.pos + 1
        while line.char(pos) == line.next { pos += 1 }
        return line.skipSpace(pos) == line.count ? pos : -1
    }

    private func htmlStyle(breaking: Bool) -> HTMLStyle? {
        guard line.next == 60 else { return nil }
        let text = NSString(units: line.text)
        return HTMLStyle.all.prefix(breaking ? 6 : 7).first { $0.open.length(in: text, at: line.pos) != nil }
    }

    private func isMathFence() -> Bool {
        line.next == 36 && line.char(line.pos + 1) == 36 && line.char(line.pos + 2) != 36
            && line.skipSpace(line.pos + 2) == line.count
    }

    private func listIndent(_ pos: Int) -> Int {
        let after = line.countIndent(pos, line.pos, line.indent)
        let skipped = line.skipSpace(pos)
        let indented = line.countIndent(skipped, pos, after)
        return indented >= after + 5 || skipped == line.count ? after + 1 : indented
    }

    // MARK: Block parsers

    private func addCode(_ marks: inout [MarkdownNode], _ from: Int, _ to: Int) {
        if let last = marks.last, last.to == from, last.kind == .codeText {
            marks[marks.count - 1].to = to
        } else {
            marks.append(MarkdownNode(kind: .codeText, from: from, to: to))
        }
    }

    private func indentedCode() -> Bool {
        let base = line.baseIndent + 4
        if line.indent < base { return false }
        let from = lineStart + line.findColumn(base)
        var to = lineStart + line.count
        var marks: [MarkdownNode] = []
        var pending: [MarkdownNode] = []
        addCode(&marks, from, to)
        while nextLine(), line.depth >= stack.count {
            if line.pos == line.count {
                addCode(&pending, lineStart - 1, lineStart)
                pending.append(contentsOf: line.markers)
            } else if line.indent < base {
                break
            } else {
                for mark in pending {
                    if mark.kind == .codeText { addCode(&marks, mark.from, mark.to) } else { marks.append(mark) }
                }
                pending.removeAll()
                addCode(&marks, lineStart - 1, lineStart)
                marks.append(contentsOf: line.markers)
                to = lineStart + line.count
                let start = lineStart + line.findColumn(line.baseIndent + 4)
                if start < to { addCode(&marks, start, to) }
            }
        }
        line.markers = pending.filter { $0.kind != .codeText } + line.markers
        add(.codeBlock, from, to, marks)
        return true
    }

    private func blockMath() -> Bool {
        guard isMathFence() else { return false }
        let from = lineStart + line.pos
        var marks = [MarkdownNode(kind: .blockMathMark, from: from, to: from + 2)]
        while nextLine(), line.depth >= stack.count {
            if isMathFence() {
                marks.append(MarkdownNode(kind: .blockMathMark, from: lineStart + line.pos, to: lineStart + line.pos + 2))
                _ = nextLine()
                break
            }
        }
        add(.blockMath, from, previousLineEnd, marks)
        return true
    }

    private func fencedCode() -> Bool {
        let fence = fenceEnd()
        if fence < 0 { return false }
        let from = lineStart + line.pos
        let ch = line.next
        let length = fence - line.pos
        let infoFrom = line.skipSpace(fence)
        let infoTo = line.skipSpaceBack(line.count, infoFrom)
        var marks = [MarkdownNode(kind: .codeMark, from: from, to: from + length)]
        if infoFrom < infoTo {
            marks.append(MarkdownNode(kind: .codeInfo, from: lineStart + infoFrom, to: lineStart + infoTo))
        }
        while nextLine(), line.depth >= stack.count {
            var i = line.pos
            if line.indent - line.baseIndent < 4 { while line.char(i) == ch { i += 1 } }
            marks.append(contentsOf: line.markers)
            if i - line.pos >= length, line.skipSpace(i) == line.count {
                marks.append(MarkdownNode(kind: .codeMark, from: lineStart + line.pos, to: lineStart + i))
                _ = nextLine()
                break
            }
        }
        add(.fencedCode, from, previousLineEnd, marks)
        return true
    }

    private func blockquote() -> Bool {
        guard line.next == 62, canNest else { return false }
        let size = line.char(line.pos + 1) == 32 ? 2 : 1
        open(.blockquote, line.pos)
        add(.quoteMark, lineStart + line.pos, lineStart + line.pos + 1)
        line.moveBase(line.pos + size)
        return true
    }

    private func horizontalRule() -> Bool {
        guard isRule(breaking: false) else { return false }
        let from = lineStart + line.pos
        _ = nextLine()
        add(.horizontalRule, from, previousLineEnd)
        return true
    }

    private func bulletList() -> Bool {
        let size = bulletSize(breaking: false)
        if size < 0 || !canNest { return false }
        list(.bulletList, size, value: line.next)
        return true
    }

    private func orderedList() -> Bool {
        let size = orderedSize(breaking: false)
        if size < 0 || !canNest { return false }
        list(.orderedList, size, value: line.char(line.pos + size - 1))
        return true
    }

    private func list(_ kind: MarkdownNode.Kind, _ size: Int, value: Int) {
        if stack[stack.count - 1].kind != kind { open(kind, line.basePos, value) }
        let base = listIndent(line.pos + size)
        open(.listItem, line.basePos, base - line.baseIndent)
        add(.listMark, lineStart + line.pos, lineStart + line.pos + size)
        line.moveBaseColumn(base)
    }

    private func atxHeading() -> Bool {
        let size = atxSize()
        if size < 0 { return false }
        let off = line.pos
        let from = lineStart + off
        let endOfSpace = line.skipSpaceBack(line.count, off)
        var after = endOfSpace
        while after > off, Int(line.text[after - 1]) == line.next { after -= 1 }
        if after == endOfSpace || after == off || !Unit.isSpace(Int(line.text[after - 1])) { after = line.count }
        var children = [MarkdownNode(kind: .headerMark, from: from, to: from + size)]
        if off + size + 1 < after {
            children += InlineParser.parse(Array(line.text[(off + size + 1)..<after]), from + size + 1)
        }
        if after < line.count {
            children.append(MarkdownNode(kind: .headerMark, from: lineStart + after, to: lineStart + endOfSpace))
        }
        let to = lineStart + line.count
        _ = nextLine()
        add(MarkdownNode.Kind(rawValue: MarkdownNode.Kind.heading1.rawValue + UInt8(size - 1)) ?? .heading1, from, to, children)
        return true
    }

    private func htmlBlock() -> Bool {
        guard let style = htmlStyle(breaking: false) else { return false }
        let from = lineStart + line.pos
        var marks: [MarkdownNode] = []
        var trailing = true
        if case .emptyLine = style.end { trailing = false }
        func ends() -> Bool {
            switch style.end {
            case .pattern(let pattern): pattern.matches(NSString(units: line.text))
            case .emptyLine: line.text.allSatisfy { $0 == 32 || $0 == 9 }
            }
        }
        while !ends(), nextLine() {
            if line.depth < stack.count {
                trailing = false
                break
            }
            marks.append(contentsOf: line.markers)
        }
        if trailing { _ = nextLine() }
        add(style.kind, from, previousLineEnd, marks)
        return true
    }

    private func setextHeading(_ leaf: Leaf) -> Bool {
        let underline = line.depth < stack.count ? -1 : setextEnd()
        if underline < 0 { return false }
        let kind: MarkdownNode.Kind = line.next == 61 ? .setextHeading1 : .setextHeading2
        let mark = MarkdownNode(kind: .headerMark, from: lineStart + line.pos, to: lineStart + underline)
        _ = nextLine()
        addLeaf(leaf, MarkdownNode(kind: kind, from: leaf.start, to: previousLineEnd,
                                   children: InlineParser.parse(leaf.content, leaf.start) + [mark]))
        return true
    }

    // MARK: Tables

    private func hasPipe(_ text: [UInt16], _ start: Int) -> Bool {
        var i = start
        while i < text.count {
            if text[i] == 124 { return true }
            i += text[i] == 92 ? 2 : 1
        }
        return false
    }

    private func isTableDelimiter(_ text: [UInt16], _ start: Int) -> Bool {
        func char(_ i: Int) -> Int { i < text.count ? Int(text[i]) : -1 }
        var i = start
        while char(i) == 62 || Unit.isWhite(char(i)) { i += 1 }
        if char(i) == 124 { i += 1 }
        var cells = 0
        while true {
            if i == text.count { return cells > 0 }
            while Unit.isWhite(char(i)) { i += 1 }
            if char(i) == 58 { i += 1 }
            guard char(i) == 45 else { return false }
            while char(i) == 45 { i += 1 }
            if char(i) == 58 { i += 1 }
            while Unit.isWhite(char(i)) { i += 1 }
            if char(i) == 124 {
                cells += 1
                i += 1
            } else {
                return i == text.count && cells > 0
            }
        }
    }

    private func rowCount(_ text: [UInt16], _ start: Int) -> Int { row(text, start).count }

    private func row(_ text: [UInt16], _ start: Int, offset: Int? = nil) -> (count: Int, cells: [MarkdownNode]) {
        var count = 0
        var first = true
        var cellStart = -1
        var cellEnd = -1
        var escaped = false
        var nodes: [MarkdownNode] = []
        func cell() {
            guard let offset else { return }
            nodes.append(MarkdownNode(kind: .tableCell, from: offset + cellStart, to: offset + cellEnd,
                                      children: InlineParser.parse(Array(text[cellStart..<cellEnd]), offset + cellStart)))
        }
        var i = start
        while i < text.count {
            let next = text[i]
            if next == 124, !escaped {
                if !first || cellStart > -1 { count += 1 }
                first = false
                if let offset {
                    if cellStart > -1 { cell() }
                    nodes.append(MarkdownNode(kind: .tableDelimiter, from: offset + i, to: offset + i + 1))
                }
                cellStart = -1
                cellEnd = -1
            } else if escaped || (next != 32 && next != 9) {
                if cellStart < 0 { cellStart = i }
                cellEnd = i + 1
            }
            escaped = !escaped && next == 92
            i += 1
        }
        if cellStart > -1 {
            count += 1
            cell()
        }
        return (count, nodes)
    }

    private func tableLine(_ leaf: inout Leaf) {
        guard let table = leaf.table else { return }
        let from = lineStart + line.pos
        let to = lineStart + line.count
        if !table.started {
            leaf.table?.started = true
            guard line.next == 45 || line.next == 58 || line.next == 124, isTableDelimiter(line.text, line.pos) else { return }
            let header = row(leaf.content, 0, offset: leaf.start)
            if header.count == rowCount(Array(line.text[line.pos...]), 0) {
                leaf.table?.rows = [
                    MarkdownNode(kind: .tableHeader, from: leaf.start, to: leaf.start + leaf.content.count, children: header.cells),
                    MarkdownNode(kind: .tableDelimiter, from: from, to: to),
                ]
            }
        } else if table.rows != nil {
            let cells = row(line.text, line.pos, offset: lineStart).cells
            leaf.table?.rows?.append(MarkdownNode(kind: .tableRow, from: from, to: to, children: cells))
        }
    }
}

private struct TableParser {
    var started = false
    var rows: [MarkdownNode]?
}

/// `[label]: url "title"`, over as many lines as it takes.
private struct ReferenceParser {
    private enum Stage { case failed, start, label, link, title }

    private(set) var elements: [MarkdownNode] = []
    private var stage = Stage.start
    private var pos = 0
    private let start: Int

    init(_ leaf: Leaf) {
        start = leaf.start
        _ = advance(leaf.content)
    }

    /// Where the definition ends, when the new line shows it is over.
    mutating func nextLine(_ content: [UInt16], _ line: Line) -> Int? {
        if stage == .failed { return nil }
        let content = content + [10] + line.scrub()
        let finish = advance(content)
        return finish > -1 && finish < content.count ? finish : nil
    }

    func finishes(_ content: [UInt16]) -> Bool {
        (stage == .link || stage == .title) && skipSpace(content, pos) == content.count
    }

    private mutating func take(_ result: Scanned, _ next: Stage) -> Bool {
        switch result {
        case .found(let node):
            pos = node.to - start
            elements.append(node)
            stage = next
            return true
        case .failed: stage = .failed
        case .unfinished: break
        }
        return false
    }

    private mutating func advance(_ content: [UInt16]) -> Int {
        while true {
            switch stage {
            case .failed: return -1
            case .start:
                if !take(scanLabel(content, pos, start, requireText: true), .label) { return -1 }
                if pos >= content.count || content[pos] != 58 {
                    stage = .failed
                    return -1
                }
                elements.append(MarkdownNode(kind: .linkMark, from: pos + start, to: pos + start + 1))
                pos += 1
            case .label:
                if !take(scanURL(content, skipSpace(content, pos), start), .link) { return -1 }
            case .link:
                let skip = skipSpace(content, pos)
                var end = 0
                if skip > pos, case .found(let title) = scanTitle(content, skip, start) {
                    let titleEnd = lineEnd(content, title.to - start)
                    if titleEnd > 0 {
                        _ = take(.found(title), .title)
                        end = titleEnd
                    }
                }
                if end == 0 { end = lineEnd(content, pos) }
                return end > 0 && end < content.count ? end : -1
            case .title: return lineEnd(content, pos)
            }
        }
    }

    private func lineEnd(_ text: [UInt16], _ from: Int) -> Int {
        var pos = from
        while pos < text.count {
            if text[pos] == 10 { break }
            if !Unit.isSpace(Int(text[pos])) { return -1 }
            pos += 1
        }
        return pos
    }
}

private enum Scanned {
    case found(MarkdownNode)
    /// The text ended before the piece did.
    case unfinished
    case failed
}

private func skipSpace(_ text: [UInt16], _ from: Int) -> Int {
    var i = from
    while i < text.count, Unit.isSpace(Int(text[i])) { i += 1 }
    return i
}

private func scanURL(_ text: [UInt16], _ start: Int, _ offset: Int) -> Scanned {
    if start < text.count, text[start] == 60 {
        var pos = start + 1
        while pos < text.count {
            if text[pos] == 62 { return .found(MarkdownNode(kind: .url, from: start + offset, to: pos + 1 + offset)) }
            if text[pos] == 60 || text[pos] == 10 { return .failed }
            pos += 1
        }
        return .unfinished
    }
    var depth = 0
    var pos = start
    var escaped = false
    scan: while pos < text.count {
        let ch = Int(text[pos])
        if Unit.isSpace(ch) {
            break
        } else if escaped {
            escaped = false
        } else if ch == 40 {
            depth += 1
        } else if ch == 41 {
            if depth == 0 { break scan }
            depth -= 1
        } else if ch == 92 {
            escaped = true
        }
        pos += 1
    }
    if pos > start { return .found(MarkdownNode(kind: .url, from: start + offset, to: pos + offset)) }
    return pos == text.count ? .unfinished : .failed
}

private func scanTitle(_ text: [UInt16], _ start: Int, _ offset: Int) -> Scanned {
    guard start < text.count, [39, 34, 40].contains(text[start]) else { return .failed }
    let end: UInt16 = text[start] == 40 ? 41 : text[start]
    var escaped = false
    var pos = start + 1
    while pos < text.count {
        if escaped {
            escaped = false
        } else if text[pos] == end {
            return .found(MarkdownNode(kind: .linkTitle, from: start + offset, to: pos + 1 + offset))
        } else if text[pos] == 92 {
            escaped = true
        }
        pos += 1
    }
    return .unfinished
}

private func scanLabel(_ text: [UInt16], _ start: Int, _ offset: Int, requireText: Bool) -> Scanned {
    var requireText = requireText
    var escaped = false
    var pos = start + 1
    let end = min(text.count, pos + 999)
    while pos < end {
        let ch = text[pos]
        if escaped {
            escaped = false
        } else if ch == 93 {
            return requireText ? .failed : .found(MarkdownNode(kind: .linkLabel, from: start + offset, to: pos + 1 + offset))
        } else {
            if requireText, !Unit.isSpace(Int(ch)) { requireText = false }
            if ch == 91 { return .failed }
            if ch == 92 { escaped = true }
        }
        pos += 1
    }
    return .unfinished
}

/// Container marks (`>`) inside a leaf, put back among its inline nodes.
private func injectMarks(_ elements: [MarkdownNode], _ marks: [MarkdownNode]) -> [MarkdownNode] {
    if marks.isEmpty { return elements }
    if elements.isEmpty { return marks }
    var result = elements
    var index = 0
    for mark in marks {
        while index < result.count, result[index].to < mark.to { index += 1 }
        if index < result.count, result[index].from < mark.from {
            result[index].children = injectMarks(result[index].children, [mark])
        } else {
            result.insert(mark, at: index)
            index += 1
        }
    }
    return result
}

// MARK: - Inline

private struct InlineParser {
    private enum Delimiter { case underscore, asterisk, highlight, strikethrough, link, image }

    private enum Part {
        case none
        /// `depth` counts the nodes inside each other, this one included.
        case node(MarkdownNode, depth: Int)
        case delimiter(Delimiter, from: Int, to: Int, opens: Bool, closes: Bool)
    }

    private let text: [UInt16]
    private let offset: Int
    private var parts: [Part] = []
    private var nsText: NSString?

    static func parse(_ text: [UInt16], _ offset: Int) -> [MarkdownNode] {
        var parser = InlineParser(text: text, offset: offset)
        return parser.run().nodes
    }

    private init(text: [UInt16], offset: Int) {
        self.text = text
        self.offset = offset
    }

    /// Positions below are inside `text`; nodes carry `offset`.
    @inline(__always) private func char(_ i: Int) -> Int { i >= 0 && i < text.count ? Int(text[i]) : -1 }

    private mutating func run() -> (nodes: [MarkdownNode], depth: Int) {
        var pos = 0
        while pos < text.count {
            let next = Int(text[pos])
            let end: Int? = switch next {
            case 92: escape(pos)
            case 38: entity(pos)
            case 96: inlineCode(pos)
            case 36: math(pos)
            case 60: htmlTag(pos)
            case 95, 42: emphasis(pos, next)
            case 61: doubled(pos, next, .highlight)
            case 126: doubled(pos, next, .strikethrough)
            case 32: hardBreak(pos)
            case 33: image(pos)
            case 91: wikilink(pos) ?? delimiter(.link, pos, pos + 1, opens: true, closes: false)
            case 35: hashtag(pos)
            case 93: linkEnd(pos)
            default: Unit.isWord(next) || next == 45 || next == 46 || next == 43 ? bareLink(pos, next) : nil
            }
            pos = end ?? pos + 1
        }
        return resolve(0)
    }

    private mutating func add(_ kind: MarkdownNode.Kind, _ from: Int, _ to: Int, _ children: [MarkdownNode] = []) -> Int {
        parts.append(.node(node(kind, from, to, children), depth: 1))
        return to
    }

    private func node(_ kind: MarkdownNode.Kind, _ from: Int, _ to: Int, _ children: [MarkdownNode] = []) -> MarkdownNode {
        MarkdownNode(kind: kind, from: from + offset, to: to + offset, children: children)
    }

    private mutating func delimiter(_ type: Delimiter, _ from: Int, _ to: Int, opens: Bool, closes: Bool) -> Int {
        parts.append(.delimiter(type, from: from, to: to, opens: opens, closes: closes))
        return to
    }

    private var hasOpenLink: Bool {
        for part in parts.reversed() {
            if case .delimiter(let type, _, _, _, _) = part, type == .link || type == .image { return true }
        }
        return false
    }

    // MARK: Pieces

    private mutating func escape(_ pos: Int) -> Int? {
        let escaped = char(pos + 1)
        if escaped > 32, escaped < 127, !Unit.isAsciiLetter(escaped), !Unit.isDigit(escaped) {
            return add(.escape, pos, pos + 2)
        }
        return escaped == 10 ? add(.hardBreak, pos, pos + 2) : nil
    }

    private mutating func entity(_ pos: Int) -> Int? {
        // `&name;`, `&#12;` or `&#x1f;`, within 30 characters.
        let limit = min(text.count, pos + 31)
        var i = pos + 1
        if char(i) == 35 {
            i += 1
            let hex = char(i) == 120 || char(i) == 88
            if hex { i += 1 }
            let digits = i
            while i < limit, Unit.isDigit(char(i)) || (hex && ((char(i) | 32) >= 97 && (char(i) | 32) <= 102)) { i += 1 }
            if i == digits { return nil }
        } else {
            let name = i
            while i < limit, Unit.isWord(char(i)) { i += 1 }
            if i == name { return nil }
        }
        return i < limit && char(i) == 59 ? add(.entity, pos, i + 1) : nil
    }

    private mutating func inlineCode(_ start: Int) -> Int? {
        if char(start - 1) == 96 { return nil }
        var pos = start + 1
        while char(pos) == 96 { pos += 1 }
        let size = pos - start
        var run = 0
        while pos < text.count {
            if text[pos] == 96 {
                run += 1
                if run == size, char(pos + 1) != 96 {
                    return add(.inlineCode, start, pos + 1, [
                        node(.codeMark, start, start + size), node(.codeMark, pos + 1 - size, pos + 1),
                    ])
                }
            } else {
                run = 0
            }
            pos += 1
        }
        return nil
    }

    private mutating func math(_ pos: Int) -> Int? {
        if char(pos - 1) == 36 { return nil }
        let length = char(pos + 1) == 36 ? 2 : 1
        if char(pos + length) == 36 || Unit.isSpace(char(pos + length)) { return nil }
        var i = pos + length
        while i < text.count {
            let code = text[i]
            if code == 10 { return nil }
            if code == 92 {
                i += 2
                continue
            }
            if code != 36 {
                i += 1
                continue
            }
            var close = 1
            while char(i + close) == 36 { close += 1 }
            if close != length || Unit.isSpace(char(i - 1)) || Unit.isDigit(char(i + close)) { return nil }
            return add(.inlineMath, pos, i + close, [
                node(.inlineMathMark, pos, pos + length), node(.inlineMathMark, i, i + close),
            ])
        }
        return nil
    }

    private static let autolink = UnitPattern("<(?:[a-z][-A-Za-z0-9_+.]+:" + UnitPattern.notSpace + #">]+|[a-z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*)>"#, .caseInsensitive)
    private static let commentTag = UnitPattern(#"<!--[^>](?:-[^-]|[^-])*?-->"#)
    private static let instruction = UnitPattern(#"<\?[\s\S]*?\?>"#)
    private static let tag: UnitPattern = {
        let s = UnitPattern.space
        return UnitPattern(#"<(?:![A-Z][\s\S]*?>|!\[CDATA\[[\s\S]*?\]\]>|/"# + s + "*[a-zA-Z][A-Za-z0-9_-]*" + s + "*>|"
            + s + "*[a-zA-Z][A-Za-z0-9_-]*(" + s + "+[a-zA-Z:_][A-Za-z0-9_.:-]*(?:" + s + "*=" + s + "*(?:"
            + UnitPattern.notSpace + #""'=<>`]+|'[^']*'|"[^"]*"))?)*"# + s + "*(/" + s + "*)?>)")
    }()

    private mutating func htmlTag(_ pos: Int) -> Int? {
        if pos == text.count - 1 { return nil }
        let string = nsText ?? NSString(units: text)
        nsText = string
        if let length = Self.autolink.length(in: string, at: pos) {
            let end = pos + length
            return add(.autolink, pos, end, [node(.linkMark, pos, pos + 1), node(.url, pos + 1, end - 1), node(.linkMark, end - 1, end)])
        }
        if let length = Self.commentTag.length(in: string, at: pos) { return add(.comment, pos, pos + length) }
        if let length = Self.instruction.length(in: string, at: pos) { return add(.processingInstruction, pos, pos + length) }
        if let length = Self.tag.length(in: string, at: pos) { return add(.htmlTag, pos, pos + length) }
        return nil
    }

    private static func isBlank(_ c: Int) -> Bool { c < 0 || Unit.isWhite(c) }

    private mutating func emphasis(_ start: Int, _ next: Int) -> Int? {
        var pos = start + 1
        while char(pos) == next { pos += 1 }
        let before = char(start - 1)
        let after = char(pos)
        let punctuationBefore = Unit.isPunctuation(before)
        let punctuationAfter = Unit.isPunctuation(after)
        let left = !Self.isBlank(after) && (!punctuationAfter || Self.isBlank(before) || punctuationBefore)
        let right = !Self.isBlank(before) && (!punctuationBefore || Self.isBlank(after) || punctuationAfter)
        return delimiter(next == 95 ? .underscore : .asterisk, start, pos,
                         opens: left && (next == 42 || !right || punctuationBefore),
                         closes: right && (next == 42 || !left || punctuationAfter))
    }

    /// `==highlight==` and `~~strikethrough~~`.
    private mutating func doubled(_ pos: Int, _ next: Int, _ type: Delimiter) -> Int? {
        if char(pos + 1) != next || char(pos + 2) == next { return nil }
        let before = char(pos - 1)
        let after = char(pos + 2)
        func isPunctuation(_ c: Int) -> Bool {
            if type == .strikethrough || (c >= 0 && c < 128) { return Unit.isPunctuation(c) }
            return c == 0xA1 || (c >= 0x2010 && c <= 0x2027)
        }
        let opens = !Self.isBlank(after) && (!isPunctuation(after) || Self.isBlank(before) || isPunctuation(before))
        let closes = !Self.isBlank(before) && (!isPunctuation(before) || Self.isBlank(after) || isPunctuation(after))
        return delimiter(type, pos, pos + 2, opens: opens, closes: closes)
    }

    private mutating func hardBreak(_ start: Int) -> Int? {
        var pos = start + 1
        while char(pos) == 32 { pos += 1 }
        return char(pos) == 10 && pos >= start + 2 ? add(.hardBreak, start, pos + 1) : nil
    }

    private mutating func image(_ pos: Int) -> Int? {
        guard char(pos + 1) == 91 else { return nil }
        if char(pos + 2) == 91, let close = wikiClose(pos + 3) {
            return add(.wikiEmbed, pos, close + 2, [node(.wikiEmbedMark, pos, pos + 3), node(.wikiEmbedMark, close, close + 2)])
        }
        return delimiter(.image, pos, pos + 2, opens: true, closes: false)
    }

    private mutating func wikilink(_ pos: Int) -> Int? {
        guard char(pos + 1) == 91, let close = wikiClose(pos + 2) else { return nil }
        return add(.wikilink, pos, close + 2, [node(.wikilinkMark, pos, pos + 2), node(.wikilinkMark, close, close + 2)])
    }

    /// Where `]]` closes a wiki link opened before `start`.
    private func wikiClose(_ start: Int) -> Int? {
        var hasContent = false
        var i = start
        while i < text.count - 1 {
            let code = text[i]
            if code == 93 { return hasContent && text[i + 1] == 93 ? i : nil }
            if code == 91 || code == 10 { return nil }
            if code != 32, code != 9 { hasContent = true }
            i += 1
        }
        return nil
    }

    private mutating func hashtag(_ pos: Int) -> Int? {
        if !Self.isBlank(char(pos - 1)) { return nil }
        var end = pos + 1
        var hasLetter = false
        while end < text.count {
            let code = Int(text[end])
            guard code == 45 || code == 95 || code == 47 || Unit.isLetterOrNumber(code) else { break }
            hasLetter = hasLetter || Unit.isLetter(code)
            end += 1
        }
        return hasLetter ? add(.hashtag, pos, end) : nil
    }

    // MARK: Bare links

    private static let bareDomains: Set<String> = ["com", "br", "net", "jp", "org", "in", "de", "ru", "it", "fr"]

    private mutating func bareLink(_ pos: Int, _ next: Int) -> Int? {
        let before = char(pos - 1)
        // A link starts a word. Most letters stop here.
        if Unit.isWord(before), before != 95 { return nil }
        let atBoundary = before < 0 || Unit.isWhite(before) || before == 40 || before == 42 || before == 95 || before == 126
        if atBoundary, Unit.isAsciiLetter(next) || Unit.isDigit(next) || next == 45, let end = bareDomainEnd(pos), !hasOpenLink {
            return add(.url, pos, end)
        }
        if before != 95, let end = autolinkEnd(pos) { return add(.url, pos, end) }
        if atBoundary, Unit.isAsciiLetter(next), let end = schemeEnd(pos), !hasOpenLink { return add(.url, pos, end) }
        return nil
    }

    private func bareDomainEnd(_ pos: Int) -> Int? {
        func isLabel(_ c: Int) -> Bool { Unit.isAsciiLetter(c) || Unit.isDigit(c) || c == 45 }
        var labels: [Range<Int>] = []
        var i = pos
        while true {
            let start = i
            while isLabel(char(i)) { i += 1 }
            if i == start {
                i -= 1 // the dot belongs to the sentence
                break
            }
            labels.append(start..<i)
            if char(i) != 46 { break }
            i += 1
        }
        guard labels.count >= 2 else { return nil }
        if char(i) == 47 { while i < text.count, !Unit.isWhite(char(i)), char(i) != 60 { i += 1 } }
        let end = trimmed(pos, i)
        // The host is judged as it reads after trimming.
        let host = text[pos..<end].split(separator: 47, maxSplits: 1, omittingEmptySubsequences: false).first ?? []
        let names = host.split(separator: 46, omittingEmptySubsequences: false)
        guard names.count >= 2, names[names.count - 2].count >= 3,
              Self.bareDomains.contains(String(decoding: names[names.count - 1], as: UTF16.self).lowercased()),
              names.allSatisfy({ !$0.isEmpty && $0.count <= 63 && $0.first != 45 && $0.last != 45 }) else { return nil }
        return end
    }

    private func schemeEnd(_ pos: Int) -> Int? {
        var i = pos + 1
        while Unit.isAsciiLetter(char(i)) || Unit.isDigit(char(i)) || char(i) == 43 || char(i) == 46 || char(i) == 45 { i += 1 }
        guard char(i) == 58, char(i + 1) == 47, char(i + 2) == 47 else { return nil }
        let start = i + 3
        i = start
        while i < text.count, !Unit.isWhite(char(i)), char(i) != 60 { i += 1 }
        let end = trimmed(pos, i)
        return end > start ? end : nil
    }

    /// GFM's own links: `www.`, `http(s)://`, `mailto:`, `xmpp:` and emails.
    private func autolinkEnd(_ pos: Int) -> Int? {
        if starts("www.", pos) { return urlEnd(pos, pos + 4) }
        if starts("http://", pos) { return urlEnd(pos, pos + 7) }
        if starts("https://", pos) { return urlEnd(pos, pos + 8) }
        func isLocal(_ c: Int) -> Bool { Unit.isWord(c) || c == 46 || c == 43 || c == 45 }
        var i = pos
        while i < pos + 100, isLocal(char(i)) { i += 1 }
        if i > pos, char(i) == 64 { return emailEnd(pos) }
        if starts("mailto:", pos) { return emailEnd(pos + 7) }
        guard starts("xmpp:", pos), let end = emailEnd(pos + 5) else { return nil }
        guard char(end) == 47 else { return end }
        var resource = end + 1
        while Unit.isAsciiLetter(char(resource)) || Unit.isDigit(char(resource)) || char(resource) == 64 || char(resource) == 46 { resource += 1 }
        return resource > end + 1 ? resource : end
    }

    private func starts(_ prefix: StaticString, _ pos: Int) -> Bool {
        prefix.withUTF8Buffer { bytes in
            pos + bytes.count <= text.count && bytes.indices.allSatisfy { text[pos + $0] == UInt16(bytes[$0]) }
        }
    }

    private func urlEnd(_ start: Int, _ from: Int) -> Int? {
        func isLabel(_ c: Int) -> Bool { Unit.isWord(c) || c == 45 }
        var labels: [Range<Int>] = []
        var i = from
        while true {
            let label = i
            while isLabel(char(i)) { i += 1 }
            if i == label {
                i -= 1
                break
            }
            labels.append(label..<i)
            if char(i) != 46 { break }
            i += 1
        }
        guard labels.count >= 2 else { return nil }
        if labels.suffix(2).contains(where: { text[$0].contains(95) }) { return nil }
        if char(i) == 58, Unit.isDigit(char(i + 1)) {
            i += 1
            while Unit.isDigit(char(i)) { i += 1 }
        }
        if char(i) == 47 { while i < text.count, !Unit.isWhite(char(i)), char(i) != 60 { i += 1 } }
        let end = trimmed(from, i)
        return hasOpenLink ? withinBrackets(start, end) : end
    }

    /// The part of a link inside `[text` that leaves the closing bracket alone.
    private func withinBrackets(_ start: Int, _ end: Int) -> Int {
        var i = start
        while i < end, text[i] != 93 {
            if text[i] == 91 {
                guard let close = text[(i + 1)..<end].firstIndex(of: 93) else { return i }
                i = close
            }
            i += 1
        }
        return i
    }

    private func emailEnd(_ from: Int) -> Int? {
        var i = from
        while Unit.isWord(char(i)) || char(i) == 46 || char(i) == 43 || char(i) == 45 { i += 1 }
        guard i > from, char(i) == 64 else { return nil }
        i += 1
        let host = i
        while Unit.isWord(char(i)) || char(i) == 45 { i += 1 }
        guard i > host, char(i) == 46 else { return nil }
        i += 1
        let rest = i
        while Unit.isWord(char(i)) || char(i) == 45 || char(i) == 46 { i += 1 }
        guard i > rest else { return nil }
        let last = char(i - 1)
        return last == 95 || last == 45 ? nil : i - (last == 46 ? 1 : 0)
    }

    /// A bare link without the punctuation that closes its sentence.
    private func trimmed(_ from: Int, _ to: Int) -> Int {
        var end = to
        while end > from {
            let last = text[end - 1]
            if [63, 33, 46, 44, 58, 42, 95, 126].contains(last) {
                end -= 1
            } else if last == 41, text[from..<end].count(where: { $0 == 41 }) > text[from..<end].count(where: { $0 == 40 }) {
                end -= 1
            } else if last == 59, let entity = entityStart(from, end) {
                end = entity
            } else {
                break
            }
        }
        return end
    }

    private func entityStart(_ from: Int, _ end: Int) -> Int? {
        var i = end - 2
        while i >= from, Unit.isWord(char(i)) { i -= 1 }
        let name = text[(i + 1)..<(end - 1)]
        guard i >= from, !name.isEmpty else { return nil }
        if char(i) == 38 { return i }
        guard char(i) == 35, i > from, char(i - 1) == 38 else { return nil }
        let isDecimal = name.allSatisfy { Unit.isDigit(Int($0)) }
        let isHex = name.first == 120 && name.count > 1
            && name.dropFirst().allSatisfy { Unit.isDigit(Int($0)) || ($0 >= 97 && $0 <= 102) }
        return isDecimal || isHex ? i - 1 : nil
    }

    // MARK: Links and emphasis

    private mutating func linkEnd(_ start: Int) -> Int? {
        for i in parts.indices.reversed() {
            guard case .delimiter(let type, let from, let to, let opens, _) = parts[i], type == .link || type == .image else { continue }
            let next = char(start + 1)
            if !opens || (skipSpace(text, to) == start && next != 40 && next != 91) {
                parts[i] = .none
                return nil
            }
            var (content, depth) = resolve(i)
            if depth >= MarkdownNode.maxDepth { (content, depth) = ([], 0) }
            parts.removeSubrange(i...)
            let link = finishLink(content, type == .link ? .link : .image, from, start + 1)
            if type == .link {
                // A link holds no link.
                for j in parts.indices {
                    if case .delimiter(.link, let from, let to, _, let closes) = parts[j] {
                        parts[j] = .delimiter(.link, from: from, to: to, opens: false, closes: closes)
                    }
                }
            }
            parts.append(.node(link, depth: depth + 1))
            return link.to - offset
        }
        return nil
    }

    private func finishLink(_ content: [MarkdownNode], _ kind: MarkdownNode.Kind, _ start: Int, _ startPos: Int) -> MarkdownNode {
        var children = [node(.linkMark, start, start + (kind == .image ? 2 : 1))] + content
        children.append(node(.linkMark, startPos - 1, startPos))
        var end = startPos
        if char(startPos) == 40 {
            var pos = skipSpace(text, startPos + 1)
            var pieces: [MarkdownNode] = []
            if case .found(let url) = scanURL(text, pos, offset) {
                pieces.append(url)
                pos = skipSpace(text, url.to - offset)
                if pos != url.to - offset, case .found(let title) = scanTitle(text, pos, offset) {
                    pieces.append(title)
                    pos = skipSpace(text, title.to - offset)
                }
            }
            if char(pos) == 41 {
                end = pos + 1
                children.append(node(.linkMark, startPos, startPos + 1))
                children += pieces
                children.append(node(.linkMark, pos, end))
            }
        } else if char(startPos) == 91, case .found(let label) = scanLabel(text, startPos, offset, requireText: false) {
            children.append(label)
            end = label.to - offset
        }
        return node(kind, start, end, children)
    }

    /// Pairs the delimiters from `from` on, and gives the nodes they make
    /// and how deep those go.
    private mutating func resolve(_ from: Int) -> (nodes: [MarkdownNode], depth: Int) {
        var i = from
        while i < parts.count {
            defer { i += 1 }
            guard case .delimiter(let type, let closeFrom, let closeTo, let closeOpens, true) = parts[i],
                  type != .link, type != .image else { continue }
            let isEmphasis = type == .underscore || type == .asterisk
            let closeSize = closeTo - closeFrom
            var found: (index: Int, from: Int, to: Int, closes: Bool)?
            var j = i - 1
            while j >= from {
                if case .delimiter(type, let openFrom, let openTo, true, let openCloses) = parts[j] {
                    let size = openTo - openFrom
                    let mismatched = isEmphasis && (closeOpens || openCloses)
                        && (size + closeSize) % 3 == 0 && (size % 3 != 0 || closeSize % 3 != 0)
                    if !mismatched {
                        found = (j, openFrom, openTo, openCloses)
                        break
                    }
                }
                j -= 1
            }
            guard let open = found else { continue }
            var start = open.from
            var end = closeTo
            var kind = type == .highlight ? MarkdownNode.Kind.highlight : .strikethrough
            var mark = type == .highlight ? MarkdownNode.Kind.highlightMark : .strikethroughMark
            if isEmphasis {
                let size = min(2, open.to - open.from, closeSize)
                start = open.to - size
                end = closeFrom + size
                kind = size == 1 ? .emphasis : .strongEmphasis
                mark = .emphasisMark
            }
            var (content, depth) = nodes(in: (j + 1)..<i)
            if depth >= MarkdownNode.maxDepth { continue }
            content.insert(node(mark, start, open.to), at: 0)
            for k in (j + 1)..<i { parts[k] = .none }
            depth += 1
            content.append(node(mark, closeFrom, end))
            let element = node(kind, start, end, content)
            parts[j] = isEmphasis && open.from != start
                ? .delimiter(type, from: open.from, to: start, opens: true, closes: open.closes) : .none
            if isEmphasis, closeTo != end {
                parts[i] = .delimiter(type, from: end, to: closeTo, opens: closeOpens, closes: true)
                parts.insert(.node(element, depth: depth), at: i)
            } else {
                parts[i] = .node(element, depth: depth)
            }
        }
        return nodes(in: from..<parts.count)
    }

    private func nodes(in range: Range<Int>) -> (nodes: [MarkdownNode], depth: Int) {
        var nodes: [MarkdownNode] = [], deepest = 0
        for case .node(let node, let depth) in parts[range] {
            nodes.append(node)
            deepest = max(deepest, depth)
        }
        return (nodes, deepest)
    }
}
