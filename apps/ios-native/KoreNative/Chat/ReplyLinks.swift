import Foundation

/// The notes and days a chat answer names, as Markdown links both apps draw
/// and open. One pass reads the whole text, so what is already a link or code
/// stays as the model wrote it: a day in a note's title is part of its title.
enum ReplyLinks {
    private static let scheme = "kore-note://"

    /// `text` with `[[Note]]`, `[[Note|label]]` and a bare `2026-12-15` as
    /// links. `dayLabel` is what the app's date chip reads for a day, nil when
    /// the words are not one.
    static func markdown(_ text: String, dayLabel: (String) -> String?) -> String {
        guard text.contains("[") || text.contains("-") else { return text }
        let whole = text as NSString
        var out = "", end = 0
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            func part(_ name: String) -> String? {
                let range = match.range(withName: name)
                return range.location == NSNotFound ? nil : whole.substring(with: range)
            }
            let link: String
            if let day = part("day") {
                guard let label = dayLabel(day) else { continue }
                link = "[\(label)](\(address(day)))"
            } else if let target = part("target") {
                link = "[\(part("alias") ?? dayLabel(target) ?? escaped(target))](\(address(target)))"
            } else if let label = part("label"), let path = part("path") {
                // CommonMark takes an address with spaces only in brackets.
                link = "\(label)(<\(path)>)"
            } else {
                continue
            }
            out += whole.substring(with: NSRange(location: end, length: match.range.location - end)) + link
            end = NSMaxRange(match.range)
        }
        return out + whole.substring(from: end)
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

    /// In reading order: code, a Markdown link to a note whose path has
    /// spaces, any other Markdown link, a web address, a wiki link, a day.
    nonisolated(unsafe) private static let pattern = try! NSRegularExpression(pattern: #"""
        (?<!`)(`+)(?!`).+?(?<!`)\1(?!`)
        |(?<label>\[[^\[\]\n]+\])\((?<path>[^()<>\n]*\ [^()<>\n]*\.md(?:\x23[^()<>\n]*)?)\)
        |\[(?:[^\[\]\n]|\[[^\[\]\n]*\])+\]\((?:[^()\n]|\([^()\n]*\))*\)
        |[A-Za-z][A-Za-z0-9+.\-]*://[^\s<>]+
        |\[\[(?<target>[^\]|\n]+)(?:\|(?<alias>[^\]\n]+))?\]\]
        |(?<![\w/\[\-])(?<day>\d{4}-\d{2}-\d{2})(?![\w\-])
        """#, options: .allowCommentsAndWhitespace)
}
