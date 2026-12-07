import Foundation

/// The search box's filter grammar, ported from Kore's
/// `packages/core/src/indexing/filter-query.ts`: typed tokens are parsed out
/// of the query and the rest stays free text for full-text search.
///
///   #tag  tag:x  -#tag  path:x  file:x  is:daily  is:pinned  links:Note
///   linked-from:Note  updated:>2026-06-01  prop:key=value  [key:value]
///   "exact phrase"  -word  -"phrase"  -path:x  -file:x
///
/// A malformed token (impossible date, empty value) stays search text, so
/// typing never makes results vanish behind a filter that is not formed yet.
struct PropertyFilter: Equatable, Sendable {
    let key: String
    /// Case-insensitive value, or nil for "the note has the property".
    let value: String?
}

struct SearchFilters: Equatable, Sendable {
    /// Lower-cased tags; every one must be carried (nested tags count).
    var tags: [String] = []
    var dailyOnly = false
    var pinnedOnly = false
    var linksTo: String?
    var linkedFrom: String?
    /// Inclusive lower bound on the note's modified time.
    var updatedAfter: Date?
    /// Exclusive upper bound.
    var updatedBefore: Date?
    var properties: [PropertyFilter] = []
    var excludedTags: [String] = []
    var paths: [String] = []
    var excludedPaths: [String] = []
    var files: [String] = []
    var excludedFiles: [String] = []
    var phrases: [String] = []
    var excludedTerms: [String] = []
    var excludedPhrases: [String] = []
}

struct ParsedSearchQuery: Equatable, Sendable {
    /// The free text left once the tokens are removed.
    var text: String
    var filters: SearchFilters
    /// True when at least one token parsed as a filter.
    var filtered: Bool

    static func parse(_ query: String) -> ParsedSearchQuery {
        var filters = SearchFilters()
        var text: [String] = []
        var filtered = false

        for token in tokenize(query) {
            let lower = token.lowercased()

            if token.count > 1, token.hasPrefix("-") {
                if applyExclusion(String(token.dropFirst()), to: &filters) {
                    filtered = true
                } else {
                    text.append(token)
                }
                continue
            }
            if let tag = tagKey(of: token) {
                filters.tags.append(tag)
                filtered = true
                continue
            }
            if let phrase = phrase(of: token) {
                filters.phrases.append(phrase)
                filtered = true
                continue
            }
            if let property = bracketProperty(of: token) {
                filters.properties.append(property)
                filtered = true
                continue
            }
            if lower.hasPrefix("path:"), let value = operatorValue(token, prefix: "path:") {
                filters.paths.append(value)
                filtered = true
                continue
            }
            if lower.hasPrefix("file:"), let value = operatorValue(token, prefix: "file:") {
                filters.files.append(value)
                filtered = true
                continue
            }
            if lower == "is:daily" {
                filters.dailyOnly = true
                filtered = true
                continue
            }
            if lower == "is:pinned" {
                filters.pinnedOnly = true
                filtered = true
                continue
            }
            if lower.hasPrefix("links:") {
                let target = unquote(String(token.dropFirst("links:".count))).trimmingCharacters(in: .whitespaces)
                if !target.isEmpty {
                    filters.linksTo = target
                    filtered = true
                    continue
                }
            }
            if lower.hasPrefix("linked-from:") {
                let target = unquote(String(token.dropFirst("linked-from:".count))).trimmingCharacters(in: .whitespaces)
                if !target.isEmpty {
                    filters.linkedFrom = target
                    filtered = true
                    continue
                }
            }
            if lower.hasPrefix("prop:") {
                let body = String(token.dropFirst("prop:".count))
                let key: String, value: String?
                if let equals = body.firstIndex(of: "=") {
                    key = String(body[..<equals])
                    value = unquote(String(body[body.index(after: equals)...])).trimmingCharacters(in: .whitespaces)
                } else {
                    key = body
                    value = nil
                }
                if isPropertyKey(key), value != "" {
                    filters.properties.append(PropertyFilter(key: key, value: value))
                    filtered = true
                    continue
                }
            }
            if lower.hasPrefix("updated:") {
                let value = String(token.dropFirst("updated:".count))
                let op = value.first.flatMap { $0 == ">" || $0 == "<" ? $0 : nil }
                let date = op == nil ? value : String(value.dropFirst())
                if let start = localDay(date) {
                    switch op {
                    case ">": filters.updatedAfter = start
                    case "<": filters.updatedBefore = start
                    default:
                        filters.updatedAfter = start
                        filters.updatedBefore = Calendar.current.date(byAdding: .day, value: 1, to: start)
                    }
                    filtered = true
                    continue
                }
            }
            text.append(token)
        }
        return ParsedSearchQuery(text: text.joined(separator: " "), filters: filters, filtered: filtered)
    }

    /// The query with the filter chips folded in, so typed tokens and chips
    /// are one query (mobile/search-filters/filter-state.ts): tags and flags
    /// add up, a link or date a token already names keeps the token's, and
    /// the updated bounds narrow to the tighter of the two.
    func adding(_ chips: SearchFilters) -> ParsedSearchQuery {
        guard chips != SearchFilters() else { return self }
        var merged = self
        for tag in chips.tags where !merged.filters.tags.contains(tag) { merged.filters.tags.append(tag) }
        merged.filters.dailyOnly = filters.dailyOnly || chips.dailyOnly
        merged.filters.pinnedOnly = filters.pinnedOnly || chips.pinnedOnly
        merged.filters.linksTo = filters.linksTo ?? chips.linksTo
        merged.filters.linkedFrom = filters.linkedFrom ?? chips.linkedFrom
        merged.filters.updatedAfter = [filters.updatedAfter, chips.updatedAfter].compactMap { $0 }.max()
        merged.filters.updatedBefore = [filters.updatedBefore, chips.updatedBefore].compactMap { $0 }.min()
        merged.filtered = true
        return merged
    }

    // MARK: Tokens

    /// Splits on whitespace, keeping `key:"quoted value"` and an Obsidian
    /// `[key:value with spaces]` whole. A `[[` is a wiki link, not a property.
    private static func tokenize(_ query: String) -> [String] {
        var tokens: [String] = []
        let chars = Array(query)
        var current = ""
        var quoted = false, bracketed = false
        for (index, char) in chars.enumerated() {
            if current.isEmpty, !quoted, char == "[", !(index + 1 < chars.count && chars[index + 1] == "[") {
                bracketed = true
                current.append(char)
            } else if bracketed, char == "]" {
                bracketed = false
                current.append(char)
            } else if char == "\"" {
                quoted.toggle()
                current.append(char)
            } else if !quoted, !bracketed, char.isWhitespace {
                if !current.isEmpty { tokens.append(current); current = "" }
            } else {
                current.append(char)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    private static func isQuoted(_ value: String) -> Bool {
        value.count >= 2 && value.hasPrefix("\"") && value.hasSuffix("\"")
    }

    private static func unquote(_ value: String) -> String {
        isQuoted(value) ? String(value.dropFirst().dropLast()) : value
    }

    /// The value of a `key:` token (quotes removed, trimmed), or nil if empty.
    private static func operatorValue(_ token: String, prefix: String) -> String? {
        let value = unquote(String(token.dropFirst(prefix.count))).trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }

    /// `#name`, `tag:#name` or `tag:name` as a lower-cased tag, else nil.
    /// The tag grammar: a letter, then letters, digits, `/`, `_`, `-`.
    private static func tagKey(of token: String) -> String? {
        var candidate = token
        if token.lowercased().hasPrefix("tag:") {
            var rest = String(token.dropFirst("tag:".count))
            if rest.hasPrefix("#") { rest.removeFirst() }
            candidate = "#" + rest
        }
        guard candidate.hasPrefix("#") else { return nil }
        let body = candidate.dropFirst().unicodeScalars
        guard let first = body.first, first.properties.generalCategory.isLetter else { return nil }
        let valid = body.dropFirst().allSatisfy { $0.properties.generalCategory.isLetter || $0.properties.generalCategory.isNumber || "/_-".unicodeScalars.contains($0) }
        return valid ? String(candidate.dropFirst()).lowercased() : nil
    }

    /// A quoted phrase full-text search can see, else nil.
    private static func phrase(of token: String) -> String? {
        guard isQuoted(token) else { return nil }
        let phrase = String(token.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        return !phrase.contains("\"") && isTokenizable(phrase) ? phrase : nil
    }

    /// Whether the full-text tokenizer (letters, numbers, private use) finds
    /// any token in `term`.
    static func isTokenizable(_ term: String) -> Bool {
        term.unicodeScalars.contains { scalar in
            let category = scalar.properties.generalCategory
            return category.isLetter || category.isNumber || category == .privateUse
        }
    }

    /// Applies one `-` token's body as an exclusion; false when it forms none.
    private static func applyExclusion(_ body: String, to filters: inout SearchFilters) -> Bool {
        let lower = body.lowercased()
        if let tag = tagKey(of: body) {
            filters.excludedTags.append(tag)
            return true
        }
        if lower.hasPrefix("path:") {
            guard let value = operatorValue(body, prefix: "path:") else { return false }
            filters.excludedPaths.append(value)
            return true
        }
        if lower.hasPrefix("file:") {
            guard let value = operatorValue(body, prefix: "file:") else { return false }
            filters.excludedFiles.append(value)
            return true
        }
        if let phrase = phrase(of: body) {
            filters.excludedPhrases.append(phrase)
            return true
        }
        if !body.contains("\""), !body.hasPrefix("-"), isTokenizable(body) {
            filters.excludedTerms.append(body)
            return true
        }
        return false
    }

    /// A property key is a plain identifier: letter or digit, then those or `_-`.
    private static func isPropertyKey(_ key: String) -> Bool {
        guard let first = key.unicodeScalars.first, first.properties.generalCategory.isLetter || first.properties.generalCategory.isNumber else { return false }
        return key.unicodeScalars.dropFirst().allSatisfy { $0.properties.generalCategory.isLetter || $0.properties.generalCategory.isNumber || "_-".unicodeScalars.contains($0) }
    }

    /// Obsidian's `[key]` / `[key:value]` property token, else nil.
    private static func bracketProperty(of token: String) -> PropertyFilter? {
        guard token.hasPrefix("["), !token.hasPrefix("[["), token.hasSuffix("]") else { return nil }
        let body = String(token.dropFirst().dropLast())
        let colon = body.firstIndex(of: ":")
        let key = (colon.map { String(body[..<$0]) } ?? body).trimmingCharacters(in: .whitespaces)
        let value = colon.map { unquote(String(body[body.index(after: $0)...]).trimmingCharacters(in: .whitespaces)).trimmingCharacters(in: .whitespaces) }
        return isPropertyKey(key) && value != "" ? PropertyFilter(key: key, value: value) : nil
    }

    /// The local start of a real `YYYY-MM-DD` day, else nil (2026-02-31 is not one).
    private static func localDay(_ text: String) -> Date? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        let calendar = Calendar.current
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.dateComponents([.year, .month, .day], from: date) == DateComponents(year: year, month: month, day: day) else { return nil }
        return date
    }

    // MARK: A trailing #tag being typed

    /// A trailing `#…` token switches the search into tag suggestions: the
    /// token is held out of the search text, so a half-typed tag never
    /// becomes a zero-result filter (mobile/search-filters/filter-state.ts).
    struct PendingTag: Equatable {
        /// The query without the trailing `#…` token.
        let rest: String
        /// What follows the `#` so far (a bare `#` lists every tag).
        let partial: String
    }

    static func pendingTag(in query: String) -> PendingTag? {
        guard let hash = query.lastIndex(of: "#") else { return nil }
        if hash != query.startIndex, !query[query.index(before: hash)].isWhitespace { return nil }
        let partial = query[query.index(after: hash)...]
        guard partial.unicodeScalars.allSatisfy({ $0.properties.generalCategory.isLetter || $0.properties.generalCategory.isNumber || "/_-".unicodeScalars.contains($0) }) else { return nil }
        return PendingTag(rest: String(query[..<hash]).trimmingCharacters(in: .whitespaces), partial: String(partial))
    }
}

private extension Unicode.GeneralCategory {
    var isLetter: Bool {
        switch self {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: false
        }
    }

    var isNumber: Bool {
        switch self {
        case .decimalNumber, .letterNumber, .otherNumber: true
        default: false
        }
    }
}
