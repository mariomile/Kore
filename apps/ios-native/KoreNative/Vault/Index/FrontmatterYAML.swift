import Foundation

/// A frontmatter value, typed as the `yaml` package types it.
/// `Sendable` is written out: inferred for a type that holds itself, it fails
/// some builds with "circular reference", depending on how files are batched.
enum FrontmatterNode: Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case list([FrontmatterNode])
    case map([(key: String, value: FrontmatterNode)])

    static func == (a: FrontmatterNode, b: FrontmatterNode) -> Bool {
        switch (a, b) {
        case (.null, .null): true
        case (.bool(let x), .bool(let y)): x == y
        case (.number(let x), .number(let y)): x == y
        case (.string(let x), .string(let y)): x == y
        case (.list(let x), .list(let y)): x == y
        case (.map(let x), .map(let y)): x.count == y.count && zip(x, y).allSatisfy { $0.key == $1.key && $0.value == $1.value }
        default: false
        }
    }

    func hash(into hasher: inout Hasher) {
        switch self {
        case .null: hasher.combine(0)
        case .bool(let value): hasher.combine(value)
        case .number(let value): hasher.combine(value)
        case .string(let text): hasher.combine(text)
        case .list(let items): hasher.combine(items)
        case .map(let entries):
            hasher.combine(entries.count)
            for (key, value) in entries { hasher.combine(key); hasher.combine(value) }
        }
    }

    /// `String(value)` for a string, number or boolean; nil for the rest.
    var scalarText: String? {
        switch self {
        case .string(let text): text
        case .bool(let value): value ? "true" : "false"
        case .number(let value): value.isFinite ? Self.text(of: value) : nil
        default: nil
        }
    }

    var string: String? { if case .string(let text) = self { text } else { nil } }

    /// A number as JavaScript writes it: `3`, `0.5`, `1e+21`.
    static func text(of value: Double) -> String {
        if value.isNaN { return "NaN" }
        if value.isInfinite { return value < 0 ? "-Infinity" : "Infinity" }
        if value == 0 { return "0" }
        // Swift finds the same shortest digits; only their layout differs.
        let parts = "\(abs(value))".split(separator: "e")
        let mantissa = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        var digits = String(mantissa[0]) + (mantissa.count > 1 ? String(mantissa[1]) : "")
        var point = mantissa[0].count + (parts.count > 1 ? Int(parts[1]) ?? 0 : 0)
        while digits.hasPrefix("0") {
            digits.removeFirst()
            point -= 1
        }
        while digits.hasSuffix("0") { digits.removeLast() }
        let sign = value < 0 ? "-" : ""
        if point > 21 || point < -5 {
            let rest = digits.dropFirst()
            return sign + digits.prefix(1) + (rest.isEmpty ? "" : "." + rest) + "e" + (point > 0 ? "+" : "-") + String(abs(point - 1))
        }
        if point <= 0 { return sign + "0." + String(repeating: "0", count: -point) + digits }
        if digits.count <= point { return sign + digits + String(repeating: "0", count: point - digits.count) }
        return sign + digits.prefix(point) + "." + digits.dropFirst(point)
    }
}

/// Reads a frontmatter block the way Kore on the Mac does, with the `yaml`
/// package: one mistake anywhere and the whole block says nothing, so a note
/// with broken properties has no type, tag or title from them on either side.
enum FrontmatterYAML {
    /// The block's keys, or nil when it is not valid YAML or not a mapping.
    static func parse(_ text: String) -> [(key: String, value: FrontmatterNode)]? {
        var reader = Reader(text)
        guard let value = try? reader.document(), case .map(let entries) = value else { return nil }
        return entries
    }
}

private struct Invalid: Error {}

private struct Reader {
    private let text: [UInt16]
    private var pos = 0
    private var anchors: [String: FrontmatterNode] = [:]
    /// Collections open around `pos`. A block nested past the limit is a
    /// mistake like any other, not a full stack.
    private var depth = 0
    private static let maxDepth = 100

    init(_ source: String) { text = Array(source.utf16) }

    private func char(_ i: Int) -> UInt16 { i < text.count && i >= 0 ? text[i] : 0 }
    private var next: UInt16 { char(pos) }
    private var atEnd: Bool { pos >= text.count }

    private static func isBlank(_ c: UInt16) -> Bool { c == 32 || c == 9 }
    private func isLineEnd(_ i: Int) -> Bool { i >= text.count || text[i] == 10 || (text[i] == 13 && (i + 1 >= text.count || text[i + 1] == 10)) }
    private func isGap(_ i: Int) -> Bool { isLineEnd(i) || Self.isBlank(text[i]) }
    private static func isFlowMark(_ c: UInt16) -> Bool { c == 44 || c == 91 || c == 93 || c == 123 || c == 125 }

    private func string(_ range: Range<Int>) -> String { String(decoding: text[range], as: UTF16.self) }

    private func column(_ i: Int) -> Int {
        var start = i
        while start > 0, text[start - 1] != 10 { start -= 1 }
        return i - start
    }

    private func lineEnd(_ from: Int) -> Int {
        var i = from
        while !isLineEnd(i) { i += 1 }
        return i
    }

    /// Past spaces, comments and line ends, to the next thing written. The
    /// indentation of that line has to be spaces.
    private mutating func skipToContent() throws {
        while !atEnd {
            var i = pos
            while Self.isBlank(char(i)) { i += 1 }
            let startsLine = pos == 0 || text[pos - 1] == 10
            if isLineEnd(i) {
                pos = min(text.count, char(i) == 13 ? i + 2 : i + 1)
                continue
            }
            if char(i) == 35, startsLine || i > pos || Self.isBlank(char(pos - 1)) {
                let end = lineEnd(i)
                pos = min(text.count, char(end) == 13 ? end + 2 : end + 1)
                continue
            }
            if startsLine, text[pos..<i].contains(9) { throw Invalid() }
            // `---` and `...` end a document: two in one block is a mistake.
            if startsLine, i == pos, text[i] == 45 || text[i] == 46, isGap(i + 3), char(i + 1) == text[i], char(i + 2) == text[i] { throw Invalid() }
            pos = i
            return
        }
    }

    /// What is left of the line after a value: nothing, or a comment.
    private mutating func finishLine() throws {
        var i = pos
        while Self.isBlank(char(i)) { i += 1 }
        if isLineEnd(i) || (char(i) == 35 && i > pos) {
            let end = lineEnd(i)
            pos = min(text.count, char(end) == 13 ? end + 2 : end + 1)
            return
        }
        throw Invalid()
    }

    mutating func document() throws -> FrontmatterNode {
        try skipToContent()
        if atEnd { return .null }
        let value = try block(parent: -1)
        try skipToContent()
        if !atEnd { throw Invalid() }
        return value
    }

    /// A value that starts on a line of its own, indented past `parent`.
    private mutating func block(parent: Int) throws -> FrontmatterNode {
        depth += 1
        defer { depth -= 1 }
        if depth > Self.maxDepth { throw Invalid() }
        let column = column(pos)
        if next == 45, isGap(pos + 1) { return try sequence(column) }
        if keyEnd(pos) != nil { return try mapping(column) }
        let value = try scalarOrFlow(parent: parent, inMapping: false)
        return value
    }

    // MARK: Block collections

    private mutating func sequence(_ column: Int) throws -> FrontmatterNode {
        var items: [FrontmatterNode] = []
        while !atEnd, self.column(pos) == column, next == 45, isGap(pos + 1) {
            pos += 1
            items.append(try entry(column, isSequence: true))
            try skipToContent()
            if !atEnd, self.column(pos) > column { throw Invalid() }
        }
        return .list(items)
    }

    /// The value after a `-`, which may open a collection on the same line.
    private mutating func entry(_ column: Int, isSequence: Bool) throws -> FrontmatterNode {
        var i = pos
        while Self.isBlank(char(i)) { i += 1 }
        if isLineEnd(i) || (char(i) == 35 && i > pos) {
            try skipToContent()
            return !atEnd && self.column(pos) > column ? try block(parent: column) : .null
        }
        let hadTab = text[pos..<i].contains(9)
        pos = i
        let opensCollection = (next == 45 && isGap(pos + 1)) || keyEnd(pos) != nil
        if opensCollection {
            if hadTab { throw Invalid() }
            return try block(parent: column)
        }
        return try scalarOrFlow(parent: column, inMapping: false)
    }

    private mutating func mapping(_ column: Int) throws -> FrontmatterNode {
        var entries: [(key: String, value: FrontmatterNode)] = []
        while !atEnd, self.column(pos) == column {
            // The package reads `[[Note]]:` as a key only where a mapping opens.
            if !entries.isEmpty, next == 91 || next == 123 { throw Invalid() }
            guard !(next == 45 && isGap(pos + 1)), let colon = keyEnd(pos) else { throw Invalid() }
            let key = try mapKey(until: colon)
            if entries.contains(where: { $0.key == key }) { throw Invalid() }
            pos = colon + 1
            entries.append((key, try mapValue(column)))
            try skipToContent()
            if !atEnd, self.column(pos) > column { throw Invalid() }
        }
        return .map(entries)
    }

    private mutating func mapValue(_ column: Int) throws -> FrontmatterNode {
        var i = pos
        while Self.isBlank(char(i)) { i += 1 }
        if isLineEnd(i) || (char(i) == 35 && i > pos) {
            try skipToContent()
            if atEnd { return .null }
            let next = self.column(pos)
            if next > column { return try block(parent: column) }
            if next == column, char(pos) == 45, isGap(pos + 1) { return try sequence(column) }
            return .null
        }
        pos = i
        if next == 45, isGap(pos + 1) { throw Invalid() }
        return try scalarOrFlow(parent: column, inMapping: true)
    }

    /// Where the `:` sits when a key starts at `start` on this line.
    private func keyEnd(_ start: Int) -> Int? {
        var i = start
        // An anchor or a tag may stand before the key.
        while char(i) == 38 || char(i) == 33 {
            while !isGap(i) { i += 1 }
            while Self.isBlank(char(i)) { i += 1 }
        }
        switch char(i) {
        case 34, 39:
            guard let end = quoteEnd(i) else { return nil }
            i = end
            while Self.isBlank(char(i)) { i += 1 }
            return char(i) == 58 && isGap(i + 1) ? i : nil
        case 91, 123:
            var depth = 0
            while !isLineEnd(i) {
                let c = char(i)
                if c == 34 || c == 39, let end = quoteEnd(i) {
                    i = end
                    continue
                }
                if c == 91 || c == 123 { depth += 1 }
                if c == 93 || c == 125 { depth -= 1 }
                i += 1
                if depth == 0 { break }
            }
            if depth != 0 { return nil }
            while Self.isBlank(char(i)) { i += 1 }
            return char(i) == 58 && isGap(i + 1) ? i : nil
        case 35, 124, 62: return nil
        default:
            while !isLineEnd(i) {
                if char(i) == 58, isGap(i + 1) { return i }
                if char(i) == 35, i > start, Self.isBlank(char(i - 1)) { return nil }
                i += 1
            }
            return nil
        }
    }

    /// Past the closing quote of a string opened at `start`, on one line.
    private func quoteEnd(_ start: Int) -> Int? {
        let quote = char(start)
        var i = start + 1
        while !isLineEnd(i) {
            if quote == 34, char(i) == 92 {
                i += 2
                continue
            }
            if char(i) == quote {
                if quote == 39, char(i + 1) == 39 {
                    i += 2
                    continue
                }
                return i + 1
            }
            i += 1
        }
        return nil
    }

    private mutating func mapKey(until colon: Int) throws -> String {
        let anchor = try properties()
        let value: FrontmatterNode
        switch next {
        case 34, 39: value = try quoted(parent: -1)
        case 91, 123: value = try flow(parent: -1)
        case 42: value = try alias()
        default:
            var end = colon
            while end > pos, Self.isBlank(char(end - 1)) { end -= 1 }
            let raw = string(pos..<end)
            if end > pos { try checkPlainStart() }
            pos = end
            value = anchor.tag == nil ? Self.plain(raw) : .string(raw)
        }
        if let name = anchor.anchor { anchors[name] = value }
        return Self.keyText(value)
    }

    private static func keyText(_ value: FrontmatterNode) -> String {
        switch value {
        case .null: ""
        case .number(let number): FrontmatterNode.text(of: number)
        case .list(let items): "[ " + items.map(keyText).joined(separator: ", ") + " ]"
        case .map(let entries): "{ " + entries.map { $0.value == .null ? $0.key : $0.key + ": " + keyText($0.value) }.joined(separator: ", ") + " }"
        default: value.scalarText ?? ""
        }
    }

    // MARK: Scalars

    /// `&anchor` and `!tag` before a value.
    private mutating func properties() throws -> (anchor: String?, tag: String?) {
        var anchor: String?
        var tag: String?
        while next == 38 || next == 33 {
            let start = pos
            while !isGap(pos) { pos += 1 }
            let name = string((start + 1)..<pos)
            if text[start] == 38 {
                if anchor != nil || name.isEmpty { throw Invalid() }
                anchor = name
            } else {
                if tag != nil { throw Invalid() }
                tag = name
            }
            while Self.isBlank(next) { pos += 1 }
        }
        return (anchor, tag)
    }

    private mutating func alias() throws -> FrontmatterNode {
        let start = pos + 1
        pos = start
        while !isGap(pos), !Self.isFlowMark(next) { pos += 1 }
        guard let value = anchors[string(start..<pos)] else { throw Invalid() }
        return value
    }

    private func checkPlainStart() throws {
        switch next {
        case 44, 37, 64, 96, 9, 93, 125: throw Invalid()
        default: break
        }
    }

    private mutating func scalarOrFlow(parent: Int, inMapping: Bool) throws -> FrontmatterNode {
        let (anchor, tag) = try properties()
        var value: FrontmatterNode
        if anchor != nil || tag != nil, isLineEnd(pos) || next == 35 {
            // The value the properties belong to is on the next line.
            try skipToContent()
            if !atEnd, column(pos) > parent || (inMapping && column(pos) == parent && next == 45 && isGap(pos + 1)) {
                value = column(pos) > parent ? try block(parent: parent) : try sequence(parent)
            } else {
                value = tag == nil ? .null : .string("")
            }
            if let anchor { anchors[anchor] = value }
            return value
        }
        switch next {
        case 124, 62:
            value = try blockScalar(parent: parent)
            if let anchor { anchors[anchor] = value }
            return value
        case 34, 39: value = try quoted(parent: parent)
        case 91, 123: value = try flow(parent: parent)
        case 42: value = try alias()
        default:
            try checkPlainStart()
            let raw = try plainText(parent: parent, inFlow: false)
            value = tag == nil || tag == "" ? Self.plain(raw) : .string(raw)
            if tag == "" { value = .string(raw) }
        }
        if let tag, tag != "" { value = Self.tagged(value, tag) }
        if let anchor { anchors[anchor] = value }
        try finishLine()
        return value
    }

    private static func tagged(_ value: FrontmatterNode, _ tag: String) -> FrontmatterNode {
        guard let raw = value.string else { return value }
        switch tag {
        case "!int", "!float", "!bool", "!null": return plain(raw)
        default: return value
        }
    }

    /// A value without quotes, over as many indented lines as it takes.
    private mutating func plainText(parent: Int, inFlow: Bool) throws -> String {
        var result = ""
        var start = pos
        while true {
            var i = pos
            while !isLineEnd(i) {
                let c = char(i)
                if c == 58, isGap(i + 1) || (inFlow && Self.isFlowMark(char(i + 1))) { break }
                if c == 35, i > 0, Self.isBlank(char(i - 1)) { break }
                if inFlow, Self.isFlowMark(c) { break }
                i += 1
            }
            var end = i
            while end > start, Self.isBlank(char(end - 1)) { end -= 1 }
            result += string(start..<end)
            pos = end
            if !isLineEnd(i) {
                if !inFlow, char(i) == 58 { throw Invalid() }
                return result
            }
            // Another line continues the value when it is indented past the parent.
            var blanks = 0
            var line = i
            while true {
                line = min(text.count, char(line) == 13 ? line + 2 : line + 1)
                if line >= text.count { return result }
                var content = line
                while Self.isBlank(char(content)) { content += 1 }
                if isLineEnd(content) {
                    if content >= text.count { return result }
                    blanks += 1
                    line = content
                    continue
                }
                var spaces = line
                while char(spaces) == 32 { spaces += 1 }
                if spaces - line <= parent || char(content) == 35 { return result }
                if inFlow, Self.isFlowMark(char(content)) || (char(content) == 58 && isGap(content + 1)) { return result }
                start = content
                pos = content
                break
            }
            result += blanks == 0 ? " " : String(repeating: "\n", count: blanks)
        }
    }

    private static let int = UnitPattern("[-+]?[0-9]+\\z")
    private static let float = UnitPattern("[-+]?(?:\\.[0-9]+|[0-9]+\\.[0-9]*)\\z")
    private static let exponent = UnitPattern("[-+]?(?:\\.[0-9]+|[0-9]+(?:\\.[0-9]*)?)[eE][-+]?[0-9]+\\z")

    static func plain(_ raw: String) -> FrontmatterNode {
        switch raw {
        case "", "~", "null", "Null", "NULL": return .null
        case "true", "True", "TRUE": return .bool(true)
        case "false", "False", "FALSE": return .bool(false)
        case ".nan", ".NaN", ".NAN": return .number(.nan)
        case ".inf", ".Inf", ".INF", "+.inf", "+.Inf", "+.INF": return .number(.infinity)
        case "-.inf", "-.Inf", "-.INF": return .number(-.infinity)
        default: break
        }
        guard let first = raw.utf8.first, (first >= 48 && first <= 57) || first == 43 || first == 45 || first == 46 else { return .string(raw) }
        if raw.hasPrefix("0o"), let value = UInt64(raw.dropFirst(2), radix: 8), raw.utf8.dropFirst(2).allSatisfy({ $0 >= 48 }) { return .number(Double(value)) }
        if raw.hasPrefix("0x"), let value = UInt64(raw.dropFirst(2), radix: 16), raw.utf8.dropFirst(2).allSatisfy({ $0 >= 48 }) { return .number(Double(value)) }
        let units = raw as NSString
        if int.length(in: units, at: 0) != nil || float.length(in: units, at: 0) != nil || exponent.length(in: units, at: 0) != nil {
            var digits = raw
            if digits.hasSuffix(".") { digits.removeLast() }
            digits = digits.replacingOccurrences(of: ".e", with: "e").replacingOccurrences(of: ".E", with: "E")
            if let value = Double(digits) { return .number(value) }
        }
        return .string(raw)
    }

    private mutating func quoted(parent: Int) throws -> FrontmatterNode {
        let quote = next
        pos += 1
        var units: [UInt16] = []
        while true {
            if atEnd { throw Invalid() }
            let c = next
            if c == quote {
                if quote == 39, char(pos + 1) == 39 {
                    units.append(39)
                    pos += 2
                    continue
                }
                pos += 1
                return .string(String(decoding: units, as: UTF16.self))
            }
            if isLineEnd(pos) {
                while let last = units.last, Self.isBlank(last) { units.removeLast() }
                units.append(contentsOf: try fold(parent: parent))
                continue
            }
            if quote == 34, c == 92 {
                if isLineEnd(pos + 1) {
                    pos += 1
                    let breaks = try fold(parent: parent)
                    if breaks != [32] { units.append(contentsOf: breaks) }
                    continue
                }
                try escape(&units)
                continue
            }
            units.append(c)
            pos += 1
        }
    }

    /// A line break inside quotes: one reads as a space, more as fewer breaks.
    private mutating func fold(parent: Int) throws -> [UInt16] {
        var breaks = 0
        while !atEnd, isLineEnd(pos) {
            pos += char(pos) == 13 ? 2 : 1
            breaks += 1
            let start = pos
            while Self.isBlank(next) { pos += 1 }
            if !atEnd, !isLineEnd(pos), pos - start <= parent { throw Invalid() }
        }
        // A backslash at the very end is followed by no line at all.
        guard breaks > 0 else { throw Invalid() }
        return breaks == 1 ? [32] : [UInt16](repeating: 10, count: breaks - 1)
    }

    private mutating func escape(_ units: inout [UInt16]) throws {
        let code = char(pos + 1)
        pos += 2
        let simple: [UInt16: UInt16] = [
            48: 0, 97: 7, 98: 8, 101: 27, 102: 12, 110: 10, 114: 13, 116: 9, 118: 11, 78: 0x85, 95: 0xA0,
            76: 0x2028, 80: 0x2029, 32: 32, 34: 34, 47: 47, 92: 92, 9: 9,
        ]
        if let value = simple[code] {
            units.append(value)
            return
        }
        guard let length = [120: 2, 117: 4, 85: 8][code], pos + length <= text.count,
              let value = UInt32(string(pos..<(pos + length)), radix: 16) else { throw Invalid() }
        pos += length
        if let scalar = Unicode.Scalar(value) {
            units.append(contentsOf: Array(String(scalar).utf16))
        } else if value <= 0xFFFF {
            units.append(UInt16(value))
        } else {
            throw Invalid()
        }
    }

    /// `|` keeps its line breaks, `>` folds them.
    private mutating func blockScalar(parent: Int) throws -> FrontmatterNode {
        let folds = next == 62
        pos += 1
        var chomp: UInt16 = 0
        var explicit: Int?
        while !isGap(pos) {
            if next == 43 || next == 45, chomp == 0 {
                chomp = next
            } else if next >= 49, next <= 57, explicit == nil {
                explicit = Int(next) - 48
            } else {
                throw Invalid()
            }
            pos += 1
        }
        try finishLine()
        var lines: [(indent: Int, text: String)] = []
        var indent = explicit.map { max(parent, 0) + $0 }
        while !atEnd {
            let end = lineEnd(pos)
            var content = pos
            while content < end, char(content) == 32 { content += 1 }
            if content == end {
                lines.append((content - pos, ""))
            } else {
                let spaces = content - pos
                if indent == nil {
                    if spaces <= parent { break }
                    indent = spaces
                    if lines.contains(where: { $0.indent > spaces }) { throw Invalid() }
                }
                if spaces < (indent ?? 0) { break }
                lines.append((spaces, string((pos + (indent ?? 0))..<end)))
            }
            pos = min(text.count, char(end) == 13 ? end + 2 : end + 1)
        }
        let width = indent ?? 0
        var texts = lines.map { $0.text.isEmpty && $0.indent > width ? String(repeating: " ", count: $0.indent - width) : $0.text }
        var trailing = 0
        while let last = texts.last, last.isEmpty {
            texts.removeLast()
            trailing += 1
        }
        if texts.isEmpty { return .string(chomp == 43 ? String(repeating: "\n", count: trailing) : "") }
        var result = ""
        if folds {
            var previousWasText = false
            var breaks = 0
            for line in texts {
                let isText = !line.isEmpty && !line.hasPrefix(" ") && !line.hasPrefix("\t")
                if line.isEmpty {
                    breaks += 1
                    continue
                }
                if result.isEmpty, breaks == 0 {
                    result = line
                } else if result.isEmpty {
                    result = String(repeating: "\n", count: breaks) + line
                } else if isText, previousWasText {
                    result += (breaks == 0 ? " " : String(repeating: "\n", count: breaks)) + line
                } else {
                    result += String(repeating: "\n", count: breaks + 1) + line
                }
                previousWasText = isText
                breaks = 0
            }
        } else {
            result = texts.joined(separator: "\n")
        }
        switch chomp {
        case 45: return .string(result)
        case 43: return .string(result + String(repeating: "\n", count: trailing + 1))
        default: return .string(result + "\n")
        }
    }

    // MARK: Flow collections

    private mutating func flow(parent: Int) throws -> FrontmatterNode {
        depth += 1
        defer { depth -= 1 }
        if depth > Self.maxDepth { throw Invalid() }
        let isList = next == 91
        let close: UInt16 = isList ? 93 : 125
        pos += 1
        var items: [FrontmatterNode] = []
        var entries: [(key: String, value: FrontmatterNode)] = []
        var needsComma = false
        while true {
            try skipFlowSpace(parent: parent)
            if atEnd { throw Invalid() }
            if next == close {
                pos += 1
                return isList ? .list(items) : .map(entries)
            }
            if next == 44 {
                if !needsComma { throw Invalid() }
                needsComma = false
                pos += 1
                continue
            }
            if needsComma { throw Invalid() }
            let keyStart = pos
            let key: FrontmatterNode = next == 58 && (isGap(pos + 1) || Self.isFlowMark(char(pos + 1))) ? .null : try flowValue(parent: parent)
            let keyClosed = pos
            try skipFlowSpace(parent: parent)
            let isJSONKey = [34, 39, 91, 123].contains(char(keyStart))
            let isPair = next == 58 && (isGap(pos + 1) || Self.isFlowMark(char(pos + 1)) || (isJSONKey && pos == keyClosed))
            if isPair {
                if isList, string(keyStart..<pos).contains("\n") { throw Invalid() }
                pos += 1
                try skipFlowSpace(parent: parent)
                let value: FrontmatterNode = next == 44 || next == close ? .null : try flowValue(parent: parent)
                let name = Self.keyText(key)
                if isList {
                    items.append(.map([(name, value)]))
                } else {
                    if entries.contains(where: { $0.key == name }) { throw Invalid() }
                    entries.append((name, value))
                }
            } else if isList {
                items.append(key)
            } else {
                let name = Self.keyText(key)
                if entries.contains(where: { $0.key == name }) { throw Invalid() }
                entries.append((name, .null))
            }
            needsComma = true
        }
    }

    private mutating func flowValue(parent: Int) throws -> FrontmatterNode {
        let (anchor, tag) = try properties()
        var value: FrontmatterNode
        switch next {
        case 34, 39: value = try quoted(parent: parent)
        case 91, 123: value = try flow(parent: parent)
        case 42: value = try alias()
        default:
            if Self.isFlowMark(next) {
                value = .null
            } else {
                try checkPlainStart()
                if next == 124 || next == 62 || next == 35 { throw Invalid() }
                let raw = try plainText(parent: parent, inFlow: true)
                value = tag == nil ? Self.plain(raw) : .string(raw)
            }
        }
        if let anchor { anchors[anchor] = value }
        return value
    }

    private mutating func skipFlowSpace(parent: Int) throws {
        while !atEnd {
            if Self.isBlank(next) {
                pos += 1
            } else if isLineEnd(pos) {
                pos += next == 13 ? 2 : 1
                var i = pos
                while Self.isBlank(char(i)) { i += 1 }
                if !isLineEnd(i), i - pos <= parent { throw Invalid() }
            } else if next == 35, pos > 0, Self.isBlank(char(pos - 1)) || char(pos - 1) == 10 {
                pos = lineEnd(pos)
            } else {
                return
            }
        }
    }
}
