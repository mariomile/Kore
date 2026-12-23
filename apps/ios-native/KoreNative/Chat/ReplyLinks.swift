import Foundation

/// The notes and days a chat answer names, as Markdown links both apps draw
/// and open. One pass reads the whole text, so what is already a link or code
/// stays as the model wrote it: a day in a note's title is part of its title.
enum ReplyLinks {
    private static let scheme = "kore-note://"

    /// A link or a day as the model wrote it, in reading order.
    struct Link {
        let range: NSRange
        /// Its words, nil when it has none of its own.
        let label: String?
        /// The note or day it names; nil for any other link, and for code.
        let target: String?
        /// What opens it.
        let address: String
        /// A day written with no link around it.
        let bareDay: Bool
    }

    static func links(in text: String) -> [Link] {
        guard text.contains("[") || text.contains("-") else { return [] }
        let whole = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: whole.length)).map { match in
            func part(_ name: String) -> String? {
                let range = match.range(withName: name)
                return range.location == NSNotFound ? nil : whole.substring(with: range)
            }
            if let target = part("day") ?? part("target") {
                return Link(range: match.range, label: part("alias"), target: target, address: address(target), bareDay: part("day") != nil)
            }
            guard let label = part("label"), let path = part("path") else {
                return Link(range: match.range, label: nil, target: nil, address: "", bareDay: false)
            }
            let target = path.removingPercentEncoding ?? path
            // A label that is the file's own name says nothing the title doesn't say better.
            let named = [target, stem(target), stem(target) + ".md"].contains(label)
            return Link(range: match.range, label: named ? nil : label, target: target, address: path, bareDay: false)
        }
    }

    /// `text` with `[[Note]]`, `[[Note|label]]` and a bare `2026-12-15` as
    /// links. `dayLabel` is what the app's date chip reads for a day, nil when
    /// the words are not one; `title` the title of the note a link names, nil
    /// while the vault has none.
    static func markdown(_ text: String, dayLabel: (String) -> String?, title: (String) -> String? = { _ in nil }) -> String {
        let whole = text as NSString
        var out = "", end = 0
        for link in links(in: text) {
            guard let target = link.target else { continue }
            let day = dayLabel(target)
            if link.bareDay, day == nil { continue }
            // CommonMark takes an address with spaces only in brackets.
            let address = link.address.contains(" ") ? "<\(link.address)>" : link.address
            out += whole.substring(with: NSRange(location: end, length: link.range.location - end))
                + "[\(link.label ?? day ?? escaped(name(target, title: title)))](\(address))"
            end = NSMaxRange(link.range)
        }
        return out + whole.substring(from: end)
    }

    /// What a note reads as: its title, else the name in the link. A file
    /// name made of a day and dashes (`2026-12-15-0930-new-oven`) reads as
    /// its words.
    static func name(_ target: String, title: (String) -> String?) -> String {
        let name = title(target) ?? stem(target)
        guard let words = name.wholeMatch(of: #/\d{4}-\d{2}-\d{2}-(?:\d{4}-)?([^\s\-]*\p{L}[^\s]*)/#)?.1 else { return name }
        let spaced = words.replacing("-", with: " ")
        return spaced.prefix(1).uppercased() + spaced.dropFirst()
    }

    /// A Markdown path's file name; any other name as it is.
    private static func stem(_ target: String) -> String {
        target.lowercased().hasSuffix(".md") ? ((target as NSString).lastPathComponent as NSString).deletingPathExtension : target
    }

    /// The note or day a link made here names; nil for any other link.
    static func target(of url: URL) -> String? {
        let address = url.absoluteString
        guard address.hasPrefix(scheme) else { return nil }
        return address.dropFirst(scheme.count).removingPercentEncoding
    }

    /// The link that opens `target`, encoded whole: a colon or a bracket in a
    /// title would end the address early.
    static func address(_ target: String) -> String {
        scheme + (target.addingPercentEncoding(withAllowedCharacters: plain) ?? "")
    }

    private static let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// A title as a link's words, its own characters never read as marks.
    private static func escaped(_ title: String) -> String {
        title.replacing(/[\\\[\]*_`~<&]/) { "\\" + $0.output }
    }

    /// In reading order: code, a Markdown link to a note's path, any
    /// other Markdown link, a web address, a wiki link, a day.
    nonisolated(unsafe) private static let pattern = try! NSRegularExpression(pattern: #"""
        (?<!`)(`+)(?!`).+?(?<!`)\1(?!`)
        |\[(?<label>[^\[\]\n]+)\]\((?<path>(?![A-Za-z][A-Za-z0-9+.\-]*:)[^()<>\n]+\.md(?:\x23[^()<>\n]*)?)\)
        |\[(?:[^\[\]\n]|\[[^\[\]\n]*\])+\]\((?:[^()\n]|\([^()\n]*\))*\)
        |[A-Za-z][A-Za-z0-9+.\-]*://[^\s<>]+
        |\[\[(?<target>[^\]|\n]+)(?:\|(?<alias>[^\]\n]+))?\]\]
        |(?<![\w/\[\-])(?<day>\d{4}-\d{2}-\d{2})(?![\w\-])
        """#, options: .allowCommentsAndWhitespace)
}
