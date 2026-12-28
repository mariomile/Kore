import Foundation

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

final class BlockParser {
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
                && [32, 120, 88, 47, 62, 45, 63].contains(leaf.content[1]) && [32, 9].contains(leaf.content[3])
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
