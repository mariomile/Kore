import Foundation

/// Tauri's `convertTaggedLineToNote`: one daily line carrying `#tag` becomes
/// a note's title and the line that replaces it.
enum TagLineConversion {
    struct Converted {
        /// The note's title.
        let title: String
        /// The line that takes the old one's place.
        let replacement: String

        /// The same once the note is at `path`, with the target its link
        /// opens: a name already taken got a numbered file, so the link names
        /// the file and reads as the title. So does one to a title with a
        /// `#` in it, which a link reads as a heading.
        func link(to path: String) -> (target: String, line: String) {
            let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            let named = stem == Vault.slug(title) || stem == Vault.titleStem(title)
            guard !named || title.contains("#") else { return (title, replacement) }
            return (stem, replacement.replacingOccurrences(of: "[[\(title)]]", with: "[[\(stem)|\(title)]]"))
        }
    }

    /// A leading list marker (bullet, ordered, or task box) to keep.
    private static let marker = try! NSRegularExpression(pattern: #"^(?:\s*(?:[-*+]|\d+[.)])\s+(?:\#(TaskMarks.box)\s+)?)?"#)
    private static let tagToken = try! NSRegularExpression(pattern: #"(?:^|\s)#(\p{L}[\p{L}\p{N}/_-]*)"#)
    private static let embeddedLink = try! NSRegularExpression(pattern: #"\[\[([^\[\]\n]*)\]\]"#)

    static func convert(line: String, tag: String) -> Converted {
        let ns = line as NSString
        let lead = marker.firstMatch(in: line, range: NSRange(location: 0, length: ns.length))?.range.length ?? 0
        let head = ns.substring(to: lead)
        var rest = ns.substring(from: lead)
        let wanted = TagMembership.fold(tag)
        // Every occurrence of this tag goes, folded the way tags match.
        for token in tagToken.matches(in: rest, range: NSRange(location: 0, length: (rest as NSString).length)).reversed() {
            guard TagMembership.fold((rest as NSString).substring(with: token.range(at: 1))) == wanted else { continue }
            rest = (rest as NSString).replacingCharacters(in: token.range, with: "")
        }
        let words = rest.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        let title = words.isEmpty ? "Untitled" : target(forTitle: words)
        return Converted(title: title, replacement: "\(head)[[\(title)]] #\(tag)")
    }

    /// Wiki links inside the title flatten to their text, so the title can
    /// itself be a link target. A title with none returns as it is.
    static func target(forTitle title: String) -> String {
        let ns = title as NSString
        var replaced = false
        var out = title
        for link in embeddedLink.matches(in: title, range: NSRange(location: 0, length: ns.length)).reversed() {
            let inner = ns.substring(with: link.range(at: 1))
            let pipe = inner.firstIndex(of: "|")
            let target = (pipe.map { String(inner[..<$0]) } ?? inner).trimmingCharacters(in: .whitespaces)
            if target.isEmpty { continue }
            replaced = true
            let alias = pipe.map { String(inner[inner.index(after: $0)...]).trimmingCharacters(in: .whitespaces) } ?? ""
            out = (out as NSString).replacingCharacters(in: link.range, with: alias.isEmpty ? target : alias)
        }
        guard replaced else { return title }
        let safe = DailyLinks.wikiLinkSafe(out)
        return safe.isEmpty ? title : safe
    }
}
