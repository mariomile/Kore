import Foundation

/// The words of the links Kore writes.
enum LinkText {
    /// `text` as a wiki link's label: what would end or split the link
    /// becomes a space, and runs of space one.
    static func label(_ text: String) -> String {
        text.replacing(/[\[\]|\s]+/, with: " ").trimmingCharacters(in: .whitespaces)
    }

    /// The wiki link that puts `text` on a picked note: `[[stem|text]]`, or
    /// just `[[stem]]` when the text already reads as the file's name. A title
    /// the file name doesn't say stays written: the link shows no other words.
    static func wikiLink(stem: String, text: String) -> String {
        let label = label(text.replacingOccurrences(of: "\\", with: " "))
        func key(_ words: String) -> String { words.precomposedStringWithCanonicalMapping.lowercased() }
        if label.isEmpty || key(label) == key(stem) { return "[[\(stem)]]" }
        return "[[\(stem)|\(label)]]"
    }

    /// The Markdown link a picked web address makes of `text`.
    static func webLink(url: String, text: String) -> String {
        "[\(text.replacingOccurrences(of: "]", with: ""))](\(url))"
    }

    /// The web address a query names, or nil when it reads as a search: one
    /// word with a scheme, a `www.` prefix or a dotted domain (a bare domain
    /// gets `https://`). Spaces always mean a search (core's `urlFromQuery`).
    static func url(fromQuery query: String) -> String? {
        let value = query.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty, value.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        if value.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*:\S+$"#, options: .regularExpression) != nil,
           value.range(of: #"^[A-Za-z]:\\"#, options: .regularExpression) == nil { return value }
        let domain = #"^(?:www\.)?[\p{L}\p{N}-]+(?:\.[\p{L}\p{N}-]+)*\.\p{L}{2,}(?:[/:?#]\S*)?$"#
        return value.range(of: domain, options: .regularExpression) != nil ? "https://" + value : nil
    }
}
