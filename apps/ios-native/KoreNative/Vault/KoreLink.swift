import Foundation

/// The verbs of Kore's link grammar that both Native apps act on the same
/// way (Tauri's lib/deep-links/parse.ts): `daily/<date>`, `search?q=`,
/// `note/<target>` and the write links `append`, `checkbox`, `task?text=`.
/// A URL is untrusted input: a malformed link of one of these verbs is
/// nothing, never a best guess.
enum KoreLink: Equatable {
    case daily(Date)
    case search(String)
    /// A note's path, title or alias, to resolve against the vault.
    case note(String)
    /// One line for today's daily note, its list marker included.
    case capture(String)

    private static let verbs: Set<String> = ["daily", "search", "note", "append", "checkbox", "task"]

    /// Whether the link names one of these verbs (a malformed one included):
    /// the app's own verbs take every other link.
    static func owns(_ url: URL) -> Bool { verbs.contains(url.host?.lowercased() ?? "") }

    static func parse(_ url: URL) -> KoreLink? {
        let argument = String(url.path.drop(while: { $0 == "/" }))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch url.host?.lowercased() {
        case "daily":
            return isoDay(argument).map(KoreLink.daily)
        case "search":
            guard argument.isEmpty, let query = items.first(where: { $0.name == "q" })?.value else { return nil }
            return .search(query)
        case "note":
            guard !argument.isEmpty else { return nil }
            return isoDay(argument).map(KoreLink.daily) ?? .note(argument)
        case let verb? where ["append", "checkbox", "task"].contains(verb):
            // One line, folded: a link can never add headings or frontmatter.
            let text = (items.first(where: { $0.name == "text" })?.value ?? "")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard argument.isEmpty, !text.isEmpty, text.count <= 10_000 else { return nil }
            let marker = ["append": "- ", "checkbox": "- [ ] ", "task": "+ [ ] "][verb]!
            return .capture(marker + text)
        default:
            return nil
        }
    }

    /// A strict `YYYY-MM-DD` (Tauri's isIsoDate): a real calendar day, nothing else.
    static func isoDay(_ text: String) -> Date? {
        guard text.count == 10 else { return nil }
        let format = DateFormatter()
        format.calendar = Calendar(identifier: .gregorian)
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        format.isLenient = false
        guard let day = format.date(from: text), format.string(from: day) == text else { return nil }
        return day
    }
}
