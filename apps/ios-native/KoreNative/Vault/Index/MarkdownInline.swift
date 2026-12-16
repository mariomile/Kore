import Foundation

struct InlineParser {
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


enum Scanned {
    case found(MarkdownNode)
    /// The text ended before the piece did.
    case unfinished
    case failed
}

func skipSpace(_ text: [UInt16], _ from: Int) -> Int {
    var i = from
    while i < text.count, Unit.isSpace(Int(text[i])) { i += 1 }
    return i
}

func scanURL(_ text: [UInt16], _ start: Int, _ offset: Int) -> Scanned {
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

func scanTitle(_ text: [UInt16], _ start: Int, _ offset: Int) -> Scanned {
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

func scanLabel(_ text: [UInt16], _ start: Int, _ offset: Int, requireText: Bool) -> Scanned {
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
