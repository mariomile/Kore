import Foundation

// The expression language of Obsidian Bases: the strings under `filters`,
// `formulas` and view `filters`, e.g.
// `file.hasTag("type/project") && status == "active"` or
// `(now() - file.mtime).days.round(0)`. A port of
// packages/core/src/bases/expression.ts (tokenizer and parser),
// evaluate.ts (evaluator), methods.ts, values.ts and dates.ts, with the same
// semantics: anything unknown is a `BaseError.evaluation`, which the view
// runner turns into "row excluded" for filters and an error cell for columns.
// Pure: everything a formula can see arrives in the `BaseRow` and the
// context, so a base never reaches beyond the vault's notes.

// MARK: Values (values.ts)

/// One note as a base sees it.
struct BaseRow: Equatable, Sendable {
    /// Graph-relative path, e.g. `Active/Projects/Kore/Kore.md`.
    let path: String
    let title: String
    /// Last modified, epoch ms.
    let mtime: Double
    /// Created, epoch ms.
    let ctime: Double
    /// File size in bytes.
    let size: Int
    /// Tags without `#`, display casing (`type/project`).
    let tags: [String]
    let properties: [String: FrontmatterValue]
    /// Paths of the notes this note links to.
    let links: [String]
    /// Paths of the notes linking to this note.
    let backlinks: [String]
}

indirect enum BaseValue: Equatable, Sendable {
    case null
    case string(String)
    case number(Double)
    case bool(Bool)
    /// `time` is false for a calendar day (`today()`, `date("2026-10-10")`).
    case date(ms: Double, time: Bool)
    case duration(Double)
    case list([BaseValue])
    /// A link to a note; `path` is nil when it resolves to nothing.
    case link(path: String?, text: String)
    case file(BaseRow)
    /// Output of `html()`: shown as its text, never as markup.
    case html(String)
    /// `note` or `formula`, the namespaces a member access reads from.
    case namespace(String)

    static let dayMs: Double = 86_400_000

    /// A frontmatter value as a base value.
    init(_ property: FrontmatterValue?) {
        switch property {
        case nil: self = .null
        case let .string(s): self = .string(s)
        case let .number(n): self = .number(n)
        case let .bool(b): self = .bool(b)
        case let .list(items): self = .list(items.map { .string($0) })
        }
    }

    /// Obsidian truthiness: null, false, 0, `""` and empty lists are false.
    var isTruthy: Bool {
        switch self {
        case .null: false
        case let .bool(b): b
        case let .number(n): n != 0
        case let .string(s): !s.isEmpty
        case let .list(items): !items.isEmpty
        case let .duration(ms): ms != 0
        default: true
        }
    }

    /// The value as display text (baseValueText).
    var text: String {
        switch self {
        case .null, .namespace: ""
        case let .string(s): s
        case let .number(n): Self.numberText(n, rounded: true)
        case let .bool(b): b ? "true" : "false"
        case let .date(ms, time): BaseDates.format(ms, time ? "YYYY-MM-DD HH:mm" : "YYYY-MM-DD")
        case let .duration(ms): "\(Self.numberText(ms / Self.dayMs, rounded: true)) days"
        case let .list(items): items.map(\.text).joined(separator: ", ")
        case let .link(_, text): text
        case let .file(row): row.title
        case let .html(html): Self.htmlText(html)
        }
    }

    /// A number as JavaScript's `String(n)` prints it; `rounded` keeps two
    /// decimals for a non-integer, as a cell shows it.
    static func numberText(_ n: Double, rounded: Bool) -> String {
        if n.isNaN { return "NaN" }
        if n.isInfinite { return n > 0 ? "Infinity" : "-Infinity" }
        let safe = n == n.rounded() && abs(n) <= 9_007_199_254_740_991
        if safe { return String(Int64(n)) }
        let value = rounded ? jsRound(n * 100) / 100 : n
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        return "\(value)"
    }

    /// Visible text of an `html()` value: tags dropped, common entities decoded.
    static func htmlText(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isList: Bool { if case .list = self { true } else { false } }
    var isDuration: Bool { if case .duration = self { true } else { false } }
    var isNumber: Bool { if case .number = self { true } else { false } }
    /// Null or the empty string: the values that sort last and equal each other.
    var isEmptyText: Bool {
        switch self {
        case .null: true
        case let .string(s): s.isEmpty
        default: false
        }
    }
}

/// JavaScript's `Math.round`: halves go up, toward positive infinity.
func jsRound(_ x: Double) -> Double { (x + 0.5).rounded(.down) }

/// JavaScript's `Number(text)`: blank text is 0, anything else not a number is NaN.
func jsNumber(_ text: String) -> Double {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.isEmpty { return 0 }
    if t == "Infinity" || t == "+Infinity" { return .infinity }
    if t == "-Infinity" { return -.infinity }
    guard t.allSatisfy({ $0.isASCII && ($0.isNumber || "+-.eE".contains($0)) }), let n = Double(t) else { return .nan }
    return n
}

/// `localeCompare`, optionally with `{ numeric: true }`, as an ordering sign.
func jsLocaleCompare(_ a: String, _ b: String, numeric: Bool) -> Int {
    switch a.compare(b, options: numeric ? [.numeric] : [], range: nil, locale: .current) {
    case .orderedAscending: -1
    case .orderedSame: 0
    case .orderedDescending: 1
    }
}

/// What an evaluation can see besides the row.
struct BaseContext {
    let row: BaseRow
    /// Evaluation time, epoch ms: one value for a whole view.
    let now: Double
    /// The base's `formulas:` section, by name.
    let formulas: [String: String]
    /// Display title of a note path (for links).
    let titleOf: (String) -> String
    /// Resolve a link target (`"Kore"`, `"Active/Kore.md"`) to a note path.
    let resolve: (String) -> String?
}

/// Formula values of one row, computed once and shared by its filters and cells.
final class BaseFormulaCache {
    var values: [String: BaseValue] = [:]
}

enum BaseValues {
    static func fail(_ message: String) -> BaseError { .evaluation(message) }

    static func folderOf(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    static func fileNameOf(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: slash)...])
    }

    static func basenameOf(_ path: String) -> String {
        let name = fileNameOf(path)
        return name.lowercased().hasSuffix(".md") ? String(name.dropLast(3)) : name
    }

    private static func stripHash(_ tag: String) -> String {
        (tag.hasPrefix("#") ? String(tag.dropFirst()) : tag).lowercased()
    }

    /// `hasTag("a")` matches `a` and its nested children (`a/b`).
    static func rowHasTag(_ row: BaseRow, _ wanted: String) -> Bool {
        let key = stripHash(wanted)
        return row.tags.contains { tag in
            let folded = stripHash(tag)
            return folded == key || folded.hasPrefix(key + "/")
        }
    }

    /// `inFolder("A/B")` holds for notes in `A/B` and its subfolders.
    static func rowInFolder(_ row: BaseRow, _ folder: String) -> Bool {
        let wanted = folder.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if wanted.isEmpty { return true }
        let own = folderOf(row.path)
        return own == wanted || own.hasPrefix(wanted + "/")
    }

    static func asNumber(_ value: BaseValue, _ whereName: String) throws -> Double {
        switch value {
        case let .number(n): return n
        case let .string(s):
            let n = jsNumber(s)
            if !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, n.isFinite { return n }
        case let .bool(b): return b ? 1 : 0
        default: break
        }
        throw fail("\(whereName) needs a number")
    }

    /// The date a value names, if any (`.date`, epoch ms, or a date string).
    static func asDate(_ value: BaseValue) -> (ms: Double, time: Bool)? {
        switch value {
        case let .date(ms, time): (ms, time)
        case let .number(n): (n, true)
        case let .string(s): BaseDates.parse(s)
        default: nil
        }
    }

    static func asDuration(_ value: BaseValue) -> Double? {
        switch value {
        case let .duration(ms): ms
        case let .string(s): BaseDates.parseDuration(s)
        default: nil
        }
    }

    /// Loose equality: null equals `""`, links equal their text or path.
    static func equal(_ left: BaseValue, _ right: BaseValue) -> Bool {
        if left.isEmptyText || right.isEmptyText { return left.isEmptyText && right.isEmptyText }
        if case .date = left { return datesEqual(left, right) }
        if case .date = right { return datesEqual(left, right) }
        if case let .list(a) = left, case let .list(b) = right {
            return a.count == b.count && zip(a, b).allSatisfy { equal($0, $1) }
        }
        if isLinkLike(left) || isLinkLike(right) { return linkKey(left) == linkKey(right) }
        if case let .number(a) = left, case let .number(b) = right { return a == b }
        return left.text == right.text
    }

    private static func datesEqual(_ left: BaseValue, _ right: BaseValue) -> Bool {
        guard let a = asDate(left), let b = asDate(right) else { return false }
        return a.ms == b.ms
    }

    private static func isLinkLike(_ value: BaseValue) -> Bool {
        switch value {
        case .link, .file: true
        default: false
        }
    }

    private static func linkKey(_ value: BaseValue) -> String {
        switch value {
        case let .link(path, text): return (path.map(basenameOf) ?? text).lowercased()
        case let .file(row): return basenameOf(row.path).lowercased()
        default:
            var s = value.text
            if s.hasPrefix("[[") { s.removeFirst(2) }
            if s.hasSuffix("]]") { s.removeLast(2) }
            return (s.split(separator: "|", omittingEmptySubsequences: false).first.map(String.init) ?? s).lowercased()
        }
    }

    /// Ordering for comparisons and sorts; nil when the kinds don't compare.
    static func compare(_ left: BaseValue, _ right: BaseValue) -> Double? {
        if case let .number(a) = left, case let .number(b) = right { return a - b }
        if case let .duration(a) = left, case let .duration(b) = right { return a - b }
        var isDate = false
        if case .date = left { isDate = true }
        if case .date = right { isDate = true }
        if isDate {
            guard let a = asDate(left), let b = asDate(right) else { return nil }
            return a.ms - b.ms
        }
        if left.isNumber || right.isNumber {
            let a: Double = if case let .number(n) = left { n } else { jsNumber(left.text) }
            let b: Double = if case let .number(n) = right { n } else { jsNumber(right.text) }
            return a.isFinite && b.isFinite ? a - b : nil
        }
        if case .null = left { return nil }
        if case .null = right { return nil }
        return Double(jsLocaleCompare(left.text, right.text, numeric: true))
    }
}

// MARK: Dates (dates.ts)

/// Date helpers for Bases: frontmatter date strings, duration literals
/// (`"7d"`, `"2 weeks"`) and moment formats. Local time throughout, like Obsidian.
enum BaseDates {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    private static let dateRE = try! NSRegularExpression(pattern: #"^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2}))?)?"#)

    /// `2026-10-10`, `2026-10-10 14:30`, `2026-10-10T14:30:00`, or nil.
    static func parse(_ text: String) -> (ms: Double, time: Bool)? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let ns = t as NSString
        guard let m = dateRE.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ i: Int) -> Int? {
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : Int(ns.substring(with: r))
        }
        var parts = DateComponents()
        parts.year = group(1)
        parts.month = group(2)
        parts.day = group(3)
        parts.hour = group(4) ?? 0
        parts.minute = group(5) ?? 0
        parts.second = group(6) ?? 0
        let cal = calendar
        // JavaScript's Date rolls months over; a day it moved is not a date.
        guard let date = cal.date(from: parts), cal.component(.day, from: date) == parts.day else { return nil }
        return (date.timeIntervalSince1970 * 1000, group(4) != nil)
    }

    private static let unitMs: [String: Double] = [
        "s": 1000, "second": 1000, "m": 60_000, "minute": 60_000, "h": 3_600_000, "hour": 3_600_000,
        "d": BaseValue.dayMs, "day": BaseValue.dayMs, "w": 7 * BaseValue.dayMs, "week": 7 * BaseValue.dayMs,
        "M": 30 * BaseValue.dayMs, "month": 30 * BaseValue.dayMs, "y": 365 * BaseValue.dayMs, "year": 365 * BaseValue.dayMs,
    ]
    private static let durationRE = try! NSRegularExpression(pattern: #"^\s*(-?\d+(?:\.\d+)?)\s*([a-z]+)\s*$"#, options: .caseInsensitive)

    /// `"7d"`, `"1 week"`, `"3 months"` to milliseconds, or nil.
    static func parseDuration(_ text: String) -> Double? {
        let ns = text as NSString
        guard let m = durationRE.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              let amount = Double(ns.substring(with: m.range(at: 1))) else { return nil }
        let unit = ns.substring(with: m.range(at: 2))
        var folded = unit.lowercased()
        if folded.hasSuffix("s") { folded.removeLast() }
        guard let ms = unitMs[unit] ?? unitMs[folded] else { return nil }
        return amount * ms
    }

    private static let tokenRE = try! NSRegularExpression(pattern: #"\[([^\]]*)\]|YYYY|YY|MMMM|MMM|MM|M|DD|D|dddd|ddd|HH|H|hh|[hAa]|mm|ss"#)

    /// Epoch ms with moment tokens, as `date.format("YYYY-MM-DD")` does
    /// (template-placeholders.ts formatMoment). Names follow the system locale.
    static func format(_ ms: Double, _ format: String) -> String {
        let when = Date(timeIntervalSince1970: ms / 1000)
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: when)
        let hour = c.hour ?? 0
        let hours12 = hour % 12 == 0 ? 12 : hour % 12
        func pad(_ n: Int) -> String { n < 10 && n >= 0 ? "0\(n)" : String(n) }
        func name(_ pattern: String) -> String {
            let f = DateFormatter()
            f.locale = .current
            f.calendar = calendar
            f.setLocalizedDateFormatFromTemplate(pattern)
            return f.string(from: when)
        }
        let ns = format as NSString
        var out = ""
        var cursor = 0
        for m in tokenRE.matches(in: format, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            cursor = m.range.location + m.range.length
            if m.range(at: 1).location != NSNotFound {
                out += ns.substring(with: m.range(at: 1))
                continue
            }
            let year = c.year ?? 0
            switch ns.substring(with: m.range) {
            case "YYYY": out += String(repeating: "0", count: max(0, 4 - String(year).count)) + String(year)
            case "YY": out += pad(year % 100)
            case "MMMM": out += name("LLLL")
            case "MMM": out += name("LLL")
            case "MM": out += pad(c.month ?? 0)
            case "M": out += String(c.month ?? 0)
            case "DD": out += pad(c.day ?? 0)
            case "D": out += String(c.day ?? 0)
            case "dddd": out += name("EEEE")
            case "ddd": out += name("EEE")
            case "HH": out += pad(hour)
            case "H": out += String(hour)
            case "hh": out += pad(hours12)
            case "h": out += String(hours12)
            case "mm": out += pad(c.minute ?? 0)
            case "ss": out += pad(c.second ?? 0)
            case "A": out += hour < 12 ? "AM" : "PM"
            case "a": out += hour < 12 ? "am" : "pm"
            case let token: out += token
            }
        }
        out += ns.substring(from: cursor)
        return out
    }

    static func startOfDay(_ ms: Double) -> Double {
        calendar.startOfDay(for: Date(timeIntervalSince1970: ms / 1000)).timeIntervalSince1970 * 1000
    }
}

// MARK: Syntax (expression.ts)

indirect enum BaseExpr: Equatable, Sendable {
    enum Literal: Equatable, Sendable {
        case string(String), number(Double), bool(Bool), null
    }

    case literal(Literal)
    case identifier(String)
    case list([BaseExpr])
    case member(BaseExpr, String)
    case index(BaseExpr, BaseExpr)
    case call(BaseExpr, [BaseExpr])
    /// `!` or `-`.
    case unary(String, BaseExpr)
    case binary(String, BaseExpr, BaseExpr)
}

enum BaseExpression {
    private enum Token: Equatable {
        case number(Double), string(String), name(String), op(String)
    }

    private static let operators = ["&&", "||", "==", "!=", ">=", "<=", ">", "<", "+", "-", "*", "/", "%", "!"]
    private static let punctuation: Set<Character> = ["(", ")", "[", "]", ",", "."]
    static let precedence: [String: Int] = [
        "||": 1, "&&": 2, "==": 3, "!=": 3, ">": 4, "<": 4, ">=": 4, "<=": 4, "+": 5, "-": 5, "*": 6, "/": 6, "%": 6,
    ]

    private static func isNameStart(_ c: Character) -> Bool { c.isLetter || c == "_" || c == "$" }
    private static func isNamePart(_ c: Character) -> Bool { isNameStart(c) || c.isNumber }
    private static func isDigit(_ c: Character) -> Bool { c.isASCII && c.isNumber }

    private static func tokenize(_ source: String) throws -> [Token] {
        let chars = Array(source)
        var tokens: [Token] = []
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace { i += 1; continue }
            if c == "\"" || c == "'" {
                var value = ""
                var end = i + 1
                while end < chars.count, chars[end] != c {
                    if chars[end] == "\\", end + 1 < chars.count { end += 1 }
                    value.append(chars[end])
                    end += 1
                }
                if end >= chars.count { throw BaseError.syntax("unterminated string in \(source)") }
                tokens.append(.string(value))
                i = end + 1
                continue
            }
            if isDigit(c) {
                var end = i
                while end < chars.count, isDigit(chars[end]) { end += 1 }
                if end + 1 < chars.count, chars[end] == ".", isDigit(chars[end + 1]) {
                    end += 1
                    while end < chars.count, isDigit(chars[end]) { end += 1 }
                }
                tokens.append(.number(Double(String(chars[i..<end])) ?? 0))
                i = end
                continue
            }
            if isNameStart(c) {
                var end = i + 1
                while end < chars.count, isNamePart(chars[end]) { end += 1 }
                tokens.append(.name(String(chars[i..<end])))
                i = end
                continue
            }
            if punctuation.contains(c) {
                tokens.append(.op(String(c)))
                i += 1
                continue
            }
            guard let op = operators.first(where: { candidate in
                let cs = Array(candidate)
                return i + cs.count <= chars.count && Array(chars[i..<(i + cs.count)]) == cs
            }) else { throw BaseError.syntax("unexpected \"\(c)\" in \(source)") }
            tokens.append(.op(op))
            i += op.count
        }
        return tokens
    }

    private struct Parser {
        let tokens: [Token]
        let source: String
        var position = 0

        mutating func parse() throws -> BaseExpr {
            let expression = try binary(0)
            if position < tokens.count { throw BaseError.syntax("unexpected trailing input in \(source)") }
            return expression
        }

        private func peek() -> Token? { position < tokens.count ? tokens[position] : nil }
        private func isOp(_ value: String) -> Bool { peek() == .op(value) }

        private mutating func expectOp(_ value: String) throws {
            guard isOp(value) else { throw BaseError.syntax("expected \"\(value)\" in \(source)") }
            position += 1
        }

        mutating func binary(_ minPrecedence: Int) throws -> BaseExpr {
            var left = try unary()
            while case let .op(op) = peek(), let p = BaseExpression.precedence[op], p > minPrecedence {
                position += 1
                let right = try binary(p)
                left = .binary(op, left, right)
            }
            return left
        }

        private mutating func unary() throws -> BaseExpr {
            if isOp("!") || isOp("-") {
                let op = isOp("!") ? "!" : "-"
                position += 1
                return .unary(op, try unary())
            }
            return try postfix(try primary())
        }

        private mutating func postfix(_ start: BaseExpr) throws -> BaseExpr {
            var expression = start
            while true {
                if isOp(".") {
                    position += 1
                    guard case let .name(name) = peek() else { throw BaseError.syntax("expected a name after \".\" in \(source)") }
                    position += 1
                    expression = .member(expression, name)
                } else if isOp("(") {
                    position += 1
                    expression = .call(expression, try arguments(")"))
                } else if isOp("[") {
                    position += 1
                    let index = try binary(0)
                    try expectOp("]")
                    expression = .index(expression, index)
                } else {
                    return expression
                }
            }
        }

        private mutating func arguments(_ close: String) throws -> [BaseExpr] {
            var args: [BaseExpr] = []
            if isOp(close) { position += 1; return args }
            while true {
                args.append(try binary(0))
                if isOp(",") { position += 1; continue }
                try expectOp(close)
                return args
            }
        }

        private mutating func primary() throws -> BaseExpr {
            guard let token = peek() else { throw BaseError.syntax("unexpected end of \(source)") }
            position += 1
            switch token {
            case let .number(n): return .literal(.number(n))
            case let .string(s): return .literal(.string(s))
            case let .name(name):
                switch name {
                case "true": return .literal(.bool(true))
                case "false": return .literal(.bool(false))
                case "null": return .literal(.null)
                default: return .identifier(name)
                }
            case .op("("):
                let inner = try binary(0)
                try expectOp(")")
                return inner
            case .op("["):
                return .list(try arguments("]"))
            case let .op(op):
                throw BaseError.syntax("unexpected \"\(op)\" in \(source)")
            }
        }
    }

    private static let lock = NSLock()
    private static var parsed: [String: BaseExpr] = [:]

    /// Parses one Bases expression. Memoized by source text: a base
    /// evaluates the same few expressions against every note in the vault.
    /// - Throws: `BaseError.syntax` on a syntax error.
    static func parse(_ source: String) throws -> BaseExpr {
        lock.lock()
        let cached = parsed[source]
        lock.unlock()
        if let cached { return cached }
        var parser = Parser(tokens: try tokenize(source), source: source)
        let expression = try parser.parse()
        lock.lock()
        if parsed.count > 2000 { parsed.removeAll() }
        parsed[source] = expression
        lock.unlock()
        return expression
    }

    /// Evaluates `source` against one row.
    /// - Throws: `BaseError.evaluation` for an unknown name or a type mismatch,
    ///   `BaseError.syntax` for a syntax error.
    static func evaluate(_ source: String, _ context: BaseContext, cache: BaseFormulaCache = BaseFormulaCache()) throws -> BaseValue {
        try BaseEvaluator(context: context, cache: cache).evaluate(parse(source), locals: [:], stack: [])
    }

    /// The value of a property id as views name them: `file.mtime`,
    /// `formula.age`, `note.status`, or a bare `status`. Read directly rather
    /// than parsed, so a frontmatter key with spaces or dashes still works.
    static func propertyValue(_ id: String, _ context: BaseContext, cache: BaseFormulaCache = BaseFormulaCache()) throws -> BaseValue {
        let evaluator = BaseEvaluator(context: context, cache: cache)
        if id.hasPrefix("file.") { return evaluator.fileField(context.row, String(id.dropFirst(5))) }
        if id.hasPrefix("formula.") { return try evaluator.formula(String(id.dropFirst(8)), stack: []) }
        let key = id.hasPrefix("note.") ? String(id.dropFirst(5)) : id
        return BaseValue(context.row.properties[key])
    }
}

// MARK: Evaluation (evaluate.ts, methods.ts)

private struct BaseEvaluator {
    let context: BaseContext
    let cache: BaseFormulaCache

    private func fail(_ message: String) -> BaseError { BaseValues.fail(message) }

    func evaluate(_ expression: BaseExpr, locals: [String: BaseValue], stack: [String]) throws -> BaseValue {
        switch expression {
        case let .literal(literal):
            switch literal {
            case let .string(s): return .string(s)
            case let .number(n): return .number(n)
            case let .bool(b): return .bool(b)
            case .null: return .null
            }
        case let .list(items):
            return .list(try items.map { try evaluate($0, locals: locals, stack: stack) })
        case let .identifier(name):
            return identifier(name, locals: locals)
        case let .member(object, name):
            return try member(evaluate(object, locals: locals, stack: stack), name, stack: stack)
        case let .index(object, index):
            return try indexInto(evaluate(object, locals: locals, stack: stack), evaluate(index, locals: locals, stack: stack), stack: stack)
        case let .unary(op, operand):
            let value = try evaluate(operand, locals: locals, stack: stack)
            return op == "!" ? .bool(!value.isTruthy) : .number(-(try BaseValues.asNumber(value, "minus")))
        case let .binary(op, left, right):
            return try binary(op, left, right, locals: locals, stack: stack)
        case let .call(callee, args):
            return try call(callee, args, locals: locals, stack: stack)
        }
    }

    private func identifier(_ name: String, locals: [String: BaseValue]) -> BaseValue {
        if let local = locals[name] { return local }
        switch name {
        case "file": return .file(context.row)
        case "note": return .namespace("note")
        case "formula": return .namespace("formula")
        case "this": return .null
        default: return BaseValue(context.row.properties[name])
        }
    }

    /// A `formula.<name>` value, computed once per row and cycle-checked.
    func formula(_ name: String, stack: [String]) throws -> BaseValue {
        if let cached = cache.values[name] { return cached }
        guard let source = context.formulas[name] else { throw fail("unknown formula \(name)") }
        if stack.contains(name) { throw fail("formula \(name) refers to itself") }
        let value = try evaluate(BaseExpression.parse(source), locals: [:], stack: stack + [name])
        cache.values[name] = value
        return value
    }

    private func member(_ object: BaseValue, _ name: String, stack: [String]) throws -> BaseValue {
        switch object {
        case .null:
            return .null
        case let .namespace(space):
            return space == "note" ? BaseValue(context.row.properties[name]) : try formula(name, stack: stack)
        case let .file(row):
            return fileField(row, name)
        case let .duration(ms):
            return Self.durationField(ms, name)
        case let .date(ms, _):
            let c = BaseDates.calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: Date(timeIntervalSince1970: ms / 1000))
            switch name {
            case "year": return .number(Double(c.year ?? 0))
            case "month": return .number(Double(c.month ?? 0))
            case "day": return .number(Double(c.day ?? 0))
            case "hour": return .number(Double(c.hour ?? 0))
            case "minute": return .number(Double(c.minute ?? 0))
            case "second": return .number(Double(c.second ?? 0))
            case "millisecond": return .number(Double(((c.nanosecond ?? 0) + 500_000) / 1_000_000 % 1000))
            default: return .null
            }
        case let .link(path, _):
            return name == "path" ? path.map(BaseValue.string) ?? .null : .null
        case let .string(s) where name == "length":
            return .number(Double(s.utf16.count))
        case let .list(items) where name == "length":
            return .number(Double(items.count))
        default:
            return .null
        }
    }

    func fileField(_ row: BaseRow, _ name: String) -> BaseValue {
        switch name {
        case "name": .string(BaseValues.fileNameOf(row.path))
        case "basename": .string(BaseValues.basenameOf(row.path))
        case "path": .string(row.path)
        case "folder": .string(BaseValues.folderOf(row.path))
        case "ext": .string("md")
        case "size": .number(Double(row.size))
        case "mtime": .date(ms: row.mtime, time: true)
        case "ctime": .date(ms: row.ctime, time: true)
        case "tags": .list(row.tags.map(BaseValue.string))
        case "links": .list(row.links.map { .link(path: $0, text: context.titleOf($0)) })
        case "backlinks": .list(row.backlinks.map { .link(path: $0, text: context.titleOf($0)) })
        case "embeds": .list([])
        case "properties": .namespace("note")
        default: .null
        }
    }

    /// JavaScript's `Array.prototype.at` / `String.prototype.at` index.
    private static func atIndex(_ raw: Double, count: Int) -> Int? {
        guard raw.isFinite else { return nil }
        var i = Int(raw.rounded(.towardZero))
        if i < 0 { i += count }
        return i >= 0 && i < count ? i : nil
    }

    private func indexInto(_ object: BaseValue, _ index: BaseValue, stack: [String]) throws -> BaseValue {
        if case let .list(items) = object, case let .number(n) = index {
            return Self.atIndex(n, count: items.count).map { items[$0] } ?? .null
        }
        if case let .string(s) = object, case let .number(n) = index {
            let units = Array(s.utf16)
            return Self.atIndex(n, count: units.count).map { .string(String(utf16CodeUnits: [units[$0]], count: 1)) } ?? .null
        }
        if case let .string(key) = index { return try member(object, key, stack: stack) }
        return .null
    }

    private func binary(_ op: String, _ leftExpression: BaseExpr, _ rightExpression: BaseExpr, locals: [String: BaseValue], stack: [String]) throws -> BaseValue {
        if op == "&&" {
            let left = try evaluate(leftExpression, locals: locals, stack: stack)
            return .bool(left.isTruthy ? try evaluate(rightExpression, locals: locals, stack: stack).isTruthy : false)
        }
        if op == "||" {
            let left = try evaluate(leftExpression, locals: locals, stack: stack)
            return .bool(left.isTruthy ? true : try evaluate(rightExpression, locals: locals, stack: stack).isTruthy)
        }
        let left = try evaluate(leftExpression, locals: locals, stack: stack)
        let right = try evaluate(rightExpression, locals: locals, stack: stack)
        switch op {
        case "==": return .bool(BaseValues.equal(left, right))
        case "!=": return .bool(!BaseValues.equal(left, right))
        case ">", "<", ">=", "<=":
            guard let order = BaseValues.compare(left, right), !order.isNaN else { return .bool(false) }
            switch op {
            case ">": return .bool(order > 0)
            case "<": return .bool(order < 0)
            case ">=": return .bool(order >= 0)
            default: return .bool(order <= 0)
            }
        case "+": return add(left, right)
        case "-": return try subtract(left, right)
        default: return try arithmetic(op, left, right)
        }
    }

    private func add(_ left: BaseValue, _ right: BaseValue) -> BaseValue {
        if case let .date(ms, time) = left, let duration = BaseValues.asDuration(right) {
            return .date(ms: ms + duration, time: time)
        }
        if case let .duration(a) = left, case let .duration(b) = right { return .duration(a + b) }
        if case let .list(a) = left, case let .list(b) = right { return .list(a + b) }
        if case let .number(a) = left, case let .number(b) = right { return .number(a + b) }
        if case .null = left, right.isNumber { return .null }
        if left.isNumber, case .null = right { return .null }
        return .string(left.text + right.text)
    }

    private func subtract(_ left: BaseValue, _ right: BaseValue) throws -> BaseValue {
        if case .null = left { return .null }
        if case .null = right { return .null }
        if case let .date(ms, time) = left {
            if !right.isDuration, let other = BaseValues.asDate(right) { return .duration(ms - other.ms) }
            if let duration = BaseValues.asDuration(right) { return .date(ms: ms - duration, time: time) }
        }
        if case let .duration(a) = left, case let .duration(b) = right { return .duration(a - b) }
        return .number(try BaseValues.asNumber(left, "subtraction") - BaseValues.asNumber(right, "subtraction"))
    }

    private func arithmetic(_ op: String, _ left: BaseValue, _ right: BaseValue) throws -> BaseValue {
        if case .null = left { return .null }
        if case .null = right { return .null }
        let a = try BaseValues.asNumber(left, op)
        let b = try BaseValues.asNumber(right, op)
        if op == "*" { return .number(a * b) }
        if b == 0 { return .null }
        // JavaScript's `%` keeps the dividend's sign, as truncatingRemainder does.
        return .number(op == "/" ? a / b : a.truncatingRemainder(dividingBy: b))
    }

    private func call(_ callee: BaseExpr, _ args: [BaseExpr], locals: [String: BaseValue], stack: [String]) throws -> BaseValue {
        if case let .identifier(name) = callee { return try globalFunction(name, args, locals: locals, stack: stack) }
        guard case let .member(objectExpression, name) = callee else { throw fail("only functions and methods can be called") }
        let target = try evaluate(objectExpression, locals: locals, stack: stack)
        if case let .list(items) = target, name == "filter" || name == "map" {
            guard let body = args.first else { throw fail("\(name) needs an expression") }
            var out: [BaseValue] = []
            for (index, item) in items.enumerated() {
                var inner = locals
                inner["value"] = item
                inner["index"] = .number(Double(index))
                let result = try evaluate(body, locals: inner, stack: stack)
                if name == "map" { out.append(result) } else if result.isTruthy { out.append(item) }
            }
            return .list(out)
        }
        let values = try args.map { try evaluate($0, locals: locals, stack: stack) }
        return try valueMethod(target, name, values)
    }

    private func globalFunction(_ name: String, _ args: [BaseExpr], locals: [String: BaseValue], stack: [String]) throws -> BaseValue {
        if name == "if" {
            guard args.count >= 2 else { throw fail("if needs a condition and a value") }
            if try evaluate(args[0], locals: locals, stack: stack).isTruthy { return try evaluate(args[1], locals: locals, stack: stack) }
            return args.count > 2 ? try evaluate(args[2], locals: locals, stack: stack) : .null
        }
        let values = try args.map { try evaluate($0, locals: locals, stack: stack) }
        let first = values.first ?? .null
        switch name {
        case "now":
            return .date(ms: context.now, time: true)
        case "today":
            return .date(ms: BaseDates.startOfDay(context.now), time: false)
        case "date":
            return BaseValues.asDate(first).map { .date(ms: $0.ms, time: $0.time) } ?? .null
        case "duration":
            return BaseValues.asDuration(first).map(BaseValue.duration) ?? .null
        case "number":
            if case .null = first { return .null }
            return .number(try BaseValues.asNumber(first, "number()"))
        case "string":
            return .string(first.text)
        case "list":
            if case .list = first { return first }
            if case .null = first { return .list([]) }
            return .list([first])
        case "html":
            return .html(first.text)
        case "link":
            let target = first.text
            let path = context.resolve(target)
            let text = values.count > 1 ? values[1].text : (path.map(context.titleOf) ?? target)
            return .link(path: path, text: text)
        case "max", "min":
            let numbers = try values.filter { $0 != .null }.map { try BaseValues.asNumber($0, name) }
            guard !numbers.isEmpty else { return .null }
            // Math.max/min: any NaN wins.
            if numbers.contains(where: \.isNaN) { return .number(.nan) }
            return .number(name == "max" ? numbers.max()! : numbers.min()!)
        case "escapeHTML":
            return .string(first.text)
        default:
            throw fail("unknown function \(name)")
        }
    }

    // MARK: Methods (methods.ts)

    private func valueMethod(_ target: BaseValue, _ name: String, _ args: [BaseValue]) throws -> BaseValue {
        let first = args.first ?? .null
        switch name {
        case "toString": return .string(target.text)
        case "isEmpty":
            if case let .html(html) = target, BaseValue.htmlText(html).isEmpty { return .bool(true) }
            return .bool(!target.isTruthy)
        case "isTruthy": return .bool(target.isTruthy)
        default: break
        }
        switch target {
        case let .file(row): return try fileMethod(row, name, args)
        case .null: return .null
        case let .number(n): return try Self.numberMethod(n, name, args)
        case let .string(s): return try Self.stringMethod(s, name, args)
        case let .list(items): return try Self.listMethod(items, name, args)
        case let .date(ms, _):
            switch name {
            case "format": return .string(BaseDates.format(ms, first.text))
            case "date": return .date(ms: BaseDates.startOfDay(ms), time: false)
            case "time": return .string(BaseDates.format(ms, "HH:mm:ss"))
            case "relative": return .string(Self.relativeText(ms - context.now))
            default: break
            }
        case .link:
            if name == "linksTo" { return .bool(false) }
            if name == "asFile" { return .null }
        default: break
        }
        throw fail("unknown method \(name)")
    }

    private func fileMethod(_ row: BaseRow, _ name: String, _ args: [BaseValue]) throws -> BaseValue {
        switch name {
        case "hasTag":
            return .bool(args.contains { BaseValues.rowHasTag(row, $0.text) })
        case "inFolder":
            return .bool(BaseValues.rowInFolder(row, (args.first ?? .string("")).text))
        case "hasProperty":
            return .bool(row.properties[(args.first ?? .string("")).text] != nil)
        case "hasLink":
            let target = args.first ?? .null
            let path: String? = switch target {
            case let .file(other): other.path
            case let .link(p, _): p
            default: context.resolve(target.text)
            }
            return .bool(path.map(row.links.contains) ?? false)
        case "asLink":
            return .link(path: row.path, text: args.first.map(\.text) ?? row.title)
        default:
            throw fail("unknown file method \(name)")
        }
    }

    static func relativeText(_ deltaMs: Double) -> String {
        let days = Int(jsRound(abs(deltaMs) / BaseValue.dayMs))
        if days == 0 { return "today" }
        let amount = days == 1 ? "1 day" : "\(days) days"
        return deltaMs < 0 ? "\(amount) ago" : "in \(amount)"
    }

    static func durationField(_ ms: Double, _ name: String) -> BaseValue {
        let units: [String: Double] = [
            "milliseconds": 1, "seconds": 1000, "minutes": 60_000, "hours": 3_600_000, "days": BaseValue.dayMs,
            "weeks": 7 * BaseValue.dayMs, "months": 30 * BaseValue.dayMs, "years": 365 * BaseValue.dayMs,
        ]
        return units[name].map { .number(ms / $0) } ?? .null
    }

    private static func numberMethod(_ target: Double, _ name: String, _ args: [BaseValue]) throws -> BaseValue {
        let digits = try args.first.map { try BaseValues.asNumber($0, name) } ?? 0
        let factor = pow(10, digits)
        switch name {
        case "round": return .number(jsRound(target * factor) / factor)
        case "floor": return .number(target.rounded(.down))
        case "ceil": return .number(target.rounded(.up))
        case "abs": return .number(abs(target))
        case "toFixed":
            guard digits.isFinite, digits >= 0, digits <= 100 else { throw BaseValues.fail("toFixed() digits argument must be between 0 and 100") }
            return .string(String(format: "%.\(Int(digits))f", target))
        default: throw BaseValues.fail("unknown number method \(name)")
        }
    }

    /// JavaScript's `slice(start, end)` bounds over `count` items.
    private static func sliceRange(_ start: Double?, _ end: Double?, count: Int) -> Range<Int> {
        func bound(_ raw: Double?, _ fallback: Int) -> Int {
            guard let raw else { return fallback }
            if raw.isNaN { return 0 }
            if raw == -.infinity { return 0 }
            if raw == .infinity { return count }
            let i = Int(raw.rounded(.towardZero))
            return i < 0 ? max(count + i, 0) : min(i, count)
        }
        let from = bound(start, 0), to = bound(end, count)
        return from < to ? from..<to : from..<from
    }

    /// `\b\p{L}` as JavaScript reads it: the boundary is an ASCII-word one.
    private static func titleCased(_ s: String) -> String {
        func isWord(_ c: Character?) -> Bool {
            guard let c, c.isASCII else { return false }
            return c.isLetter || c.isNumber || c == "_"
        }
        var out = ""
        var previous: Character?
        for c in s {
            out += c.isLetter && isWord(previous) != isWord(c) ? c.uppercased() : String(c)
            previous = c
        }
        return out
    }

    private static func stringMethod(_ target: String, _ name: String, _ args: [BaseValue]) throws -> BaseValue {
        let first = args.first ?? .null
        let texts = args.map(\.text)
        func includes(_ needle: String) -> Bool { needle.isEmpty || target.contains(needle) }
        switch name {
        case "contains": return .bool(includes(first.text))
        case "containsAll": return .bool(texts.allSatisfy(includes))
        case "containsAny": return .bool(texts.contains(where: includes))
        case "startsWith": return .bool(target.hasPrefix(first.text))
        case "endsWith": return .bool(target.hasSuffix(first.text))
        case "lower": return .string(target.lowercased())
        case "upper": return .string(target.uppercased())
        case "title": return .string(titleCased(target))
        case "trim": return .string(target.trimmingCharacters(in: .whitespacesAndNewlines))
        case "reverse":
            var scalars = String.UnicodeScalarView()
            scalars.append(contentsOf: target.unicodeScalars.reversed())
            return .string(String(scalars))
        case "repeat":
            let n = max(0, try BaseValues.asNumber(first, "repeat"))
            guard n.isFinite else { throw BaseValues.fail("Invalid count value: Infinity") }
            return .string(String(repeating: target, count: Int(n)))
        case "replace":
            let needle = first.text
            return .string(needle.isEmpty ? target : target.replacingOccurrences(of: needle, with: (args.count > 1 ? args[1] : .string("")).text))
        case "slice":
            let units = Array(target.utf16)
            let range = sliceRange(try args.first.map { try BaseValues.asNumber($0, "slice") },
                                   try args.count > 1 ? BaseValues.asNumber(args[1], "slice") : nil, count: units.count)
            return .string(String(utf16CodeUnits: Array(units[range]), count: range.count))
        case "split":
            let separator = first.text
            let parts: [String] = separator.isEmpty ? target.map(String.init) : target.components(separatedBy: separator)
            let limit = try args.count > 1 ? BaseValues.asNumber(args[1], "split") : nil
            let kept = limit.map { Array(parts[sliceRange(0, $0, count: parts.count)]) } ?? parts
            return .list(kept.map(BaseValue.string))
        default:
            throw BaseValues.fail("unknown text method \(name)")
        }
    }

    private static func listMethod(_ items: [BaseValue], _ name: String, _ args: [BaseValue]) throws -> BaseValue {
        let first = args.first ?? .null
        switch name {
        case "contains": return .bool(items.contains { BaseValues.equal($0, first) })
        case "containsAll": return .bool(args.allSatisfy { arg in items.contains { BaseValues.equal($0, arg) } })
        case "containsAny": return .bool(args.contains { arg in items.contains { BaseValues.equal($0, arg) } })
        case "join":
            if case .null = first { return .string(items.map(\.text).joined(separator: ",")) }
            return .string(items.map(\.text).joined(separator: first.text))
        case "reverse": return .list(items.reversed())
        case "sort":
            // Stable, like Array.prototype.sort; kinds that don't compare stay put.
            let sorted = items.enumerated().sorted { a, b in
                let order = BaseValues.compare(a.element, b.element) ?? 0
                return order != 0 && !order.isNaN ? order < 0 : a.offset < b.offset
            }
            return .list(sorted.map(\.element))
        case "unique":
            var seen: [BaseValue] = []
            for item in items where !seen.contains(where: { BaseValues.equal($0, item) }) { seen.append(item) }
            return .list(seen)
        case "flat":
            return .list(items.flatMap { item -> [BaseValue] in
                if case let .list(inner) = item { return inner }
                return [item]
            })
        case "slice":
            let range = sliceRange(try args.first.map { try BaseValues.asNumber($0, "slice") },
                                   try args.count > 1 ? BaseValues.asNumber(args[1], "slice") : nil, count: items.count)
            return .list(Array(items[range]))
        default:
            throw BaseValues.fail("unknown list method \(name)")
        }
    }
}
