import Foundation

/// A filter a search offers by name, so nobody has to know what to type.
enum SearchOperator: CaseIterable {
    case tag, folder, file, property, phrase, without

    var title: String {
        switch self {
        case .tag: "Tag"
        case .folder: "Folder"
        case .file: "File"
        case .property: "Property"
        case .phrase: "Exact phrase"
        case .without: "Without"
        }
    }

    /// What it types (`SearchQuery`'s grammar).
    var token: String {
        switch self {
        case .tag: "tag:"
        case .folder: "path:"
        case .file: "file:"
        case .property: "["
        case .phrase: "\""
        case .without: "-"
        }
    }

    /// The query with this filter opened at its end. One opened and left
    /// empty gives way to it; a command (`>`) has no filters.
    func typed(into query: String) -> String {
        guard !query.hasPrefix(">") else { return token }
        var words = query.split(separator: " ")
        if Self.isOpen(words.last) { words.removeLast() }
        return (words.map(String.init) + [token]).joined(separator: " ")
    }

    /// Whether a query's last word is a filter still without its value.
    static func isOpen(_ word: Substring?) -> Bool { allCases.contains { $0.token[...] == word } }
}

/// The filter still open at the end of a query: its choices are listed
/// instead of results, so a half-typed one never finds nothing.
struct PendingFilter: Equatable {
    enum Kind { case tag, folder, type }

    let kind: Kind
    /// The query without it: what is searched meanwhile.
    let rest: String
    /// What is typed of the value so far.
    let partial: String
    private let excluded: Bool

    static func of(_ query: String) -> PendingFilter? {
        for (kind, token) in [(Kind.tag, "tag:"), (.folder, "path:"), (.type, "[")] {
            guard let start = query.range(of: token, options: [.backwards, .caseInsensitive]) else { continue }
            var before = query[..<start.lowerBound]
            let excluded = before.last == "-"
            if excluded { before = before.dropLast() }
            // The grammar leaves out tags and folders, not properties.
            if excluded, kind == .type { continue }
            guard before.last?.isWhitespace ?? true, let partial = open(query[start.upperBound...], kind) else { continue }
            return PendingFilter(kind: kind, rest: before.trimmingCharacters(in: .whitespaces), partial: partial, excluded: excluded)
        }
        return nil
    }

    /// The value as far as it is typed; nil once it is closed, or not one of ours.
    private static func open(_ value: Substring, _ kind: Kind) -> String? {
        switch kind {
        case .tag:
            return value.contains(where: \.isWhitespace) ? nil : String(value.drop { $0 == "#" })
        case .folder:
            guard value.first == "\"" else { return value.contains(where: \.isWhitespace) ? nil : String(value) }
            return value.dropFirst().contains("\"") ? nil : String(value.dropFirst())
        case .type:
            guard !value.contains("]"), !value.contains("[") else { return nil }
            guard let colon = value.firstIndex(of: ":") else { return "type".hasPrefix(value.lowercased()) ? "" : nil }
            guard value[..<colon].lowercased() == "type" else { return nil }
            return value[value.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
    }

    /// The query with `value` chosen, ready for the next word.
    func choosing(_ value: String) -> String {
        let quoted = value.contains(where: \.isWhitespace) ? "\"\(value)\"" : value
        let token = switch kind {
        case .tag: "tag:" + value
        case .folder: "path:" + quoted
        case .type: "[type:\(value)]"
        }
        return (rest.isEmpty ? "" : rest + " ") + (excluded ? "-" : "") + token + " "
    }
}

enum SearchHelp {
    /// Whether a query is only words, so a note could be named after it.
    static func isPlain(_ query: String) -> Bool {
        let words = query.trimmingCharacters(in: .whitespaces)
        // A filter just opened (`file:`, `-`) waits for its value.
        guard !SearchOperator.isOpen(words.split(separator: " ").last) else { return false }
        return !words.isEmpty && !words.hasPrefix(">") && !words.contains("\"") && PendingFilter.of(words) == nil && !ParsedSearchQuery.parse(words).filtered
    }

    /// What to search while a query is being typed: a filter still open at
    /// its end is held out, so typing one never empties the results.
    static func searched(_ query: String) -> String {
        if let pending = PendingFilter.of(query) { return pending.rest }
        guard let last = query.split(separator: " ").last, SearchOperator.isOpen(last) else { return query }
        return String(query[..<last.startIndex]).trimmingCharacters(in: .whitespaces)
    }

    /// The words and phrases a query looks for in the text.
    static func words(_ query: String) -> [String] {
        let parsed = ParsedSearchQuery.parse(query)
        return parsed.filters.phrases + parsed.text.split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }.filter(ParsedSearchQuery.isTokenizable)
    }

    /// The sentence cut to open a word or two before its first match, which a
    /// short row would otherwise push off its end.
    static func opening(of text: String, words: [String], within room: Int = 24) -> String {
        marks(in: text, words: words).first.map { opening(of: text, at: $0, within: room) } ?? text
    }

    /// The same for a match already found.
    static func opening(of text: String, at first: Range<String.Index>, within room: Int = 24) -> String {
        guard text.distance(from: text.startIndex, to: first.lowerBound) > room else { return text }
        let near = text.index(first.lowerBound, offsetBy: -room / 2)
        let start = text[near..<first.lowerBound].firstIndex(where: \.isWhitespace).map { text.index(after: $0) } ?? first.lowerBound
        return "…" + text[start...]
    }

    /// Where `text` says them, in order and never overlapping: at the start
    /// of a word, as search finds them, or anywhere in a script without spaces.
    static func marks(in text: String, words: [String]) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        for word in words {
            var from = text.startIndex
            while from < text.endIndex, let range = text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex) {
                from = range.upperBound
                let starts = range.lowerBound == text.startIndex || !joins(text[text.index(before: range.lowerBound)]) || !joins(text[range.lowerBound])
                if starts, !found.contains(where: { $0.overlaps(range) }) { found.append(range) }
            }
        }
        return found.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// A letter or digit of a script that puts spaces between words.
    private static func joins(_ character: Character) -> Bool {
        guard character.isLetter || character.isNumber, let scalar = character.unicodeScalars.first else { return false }
        return !VaultSearch.isUnsegmented(scalar)
    }
}
