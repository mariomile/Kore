import Foundation

/// What a line of a reply shows instead of its words, on both apps: a note
/// as a card, or pictures of the vault.
enum ReplyEmbed: Equatable {
    /// `::note{path="Projects/Atlas.md"}` on a line of its own (core's
    /// note-directives.ts).
    case note(String)
    case pictures([ImageAtoms.Atom])

    /// `line` without the spaces around it; nil when it reads as words.
    static func read(_ line: String) -> ReplyEmbed? {
        if let match = line.wholeMatch(of: /::note\{path="([^"]+)"\}/) {
            return isSafe(path: String(match.1)) ? .note(String(match.1)) : nil
        }
        let text = line as NSString
        guard let pictures = ImageAtoms.pictureLine(NSRange(location: 0, length: text.length), in: text),
              !pictures.contains(where: { ImageEmbed.isWeb($0.source) }) else { return nil }
        return .pictures(pictures)
    }

    /// The last line of an answer still being written, as it can be shown: its
    /// open marks closed, and an embed it has only begun held back.
    static func settled(_ line: String) -> String {
        if line.hasPrefix("::"), "::note{".hasPrefix(line) || (line.hasPrefix("::note{") && !line.contains("}")) { return "" }
        guard let begun = line.firstRange(of: /\[?!\[(?:\[[^\]]*\]?|[^\[\]][^\]]*|[^\[\]]?[^\]]*\](?:\([^)]*)?)?$/) else { return ReplyMarks.closed(line) }
        let start = NSRange(begun, in: line).location
        return ReplyMarks.closed(codeSpans(line).contains { NSLocationInRange(start, $0) } ? line : String(line[..<begun.lowerBound]))
    }

    /// Where `text` quotes code between backticks: what it holds stays as written.
    private static func codeSpans(_ text: String) -> [NSRange] {
        text.contains("`") ? codePattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).map(\.range) : []
    }

    nonisolated(unsafe) private static let codePattern = try! NSRegularExpression(pattern: #"(?<!`)(`+)(?!`).+?(?<!`)\1(?!`)"#)

    /// `text` with the embeds inside it as words. A picture on the web is a
    /// link to it: its address is the model's, so drawing it would tell that
    /// site what the answer holds before anyone chose to open it.
    static func words(_ text: String) -> String {
        guard text.contains("![") else { return text }
        let whole = text as NSString
        let code = codeSpans(text)
        var out = text
        for match in ImageAtoms.embedPattern.matches(in: text, range: NSRange(location: 0, length: whole.length)).reversed() {
            let embed = whole.substring(with: match.range)
            guard !code.contains(where: { NSIntersectionRange($0, match.range).length > 0 }), let range = Range(match.range, in: out) else { continue }
            guard let source = ImageEmbed.read(embed)?.source else {
                // A note's embed reads as its link.
                out.replaceSubrange(range, with: embed.dropFirst())
                continue
            }
            let name = name(of: embed, source)
            // `[![logo](a.png)](https://…)`: the link around it stays.
            let linked = match.range.location > 0 && whole.substring(with: NSRange(location: match.range.location - 1, length: 1)) == "["
                && whole.substring(from: NSMaxRange(match.range)).hasPrefix("](")
            out.replaceSubrange(range, with: ImageEmbed.isWeb(source) && !linked ? "[\(name)](<\(source)>)" : name)
        }
        return out
    }

    /// What a picture is called: its description, else its file or site.
    private static func name(of embed: String, _ source: String) -> String {
        if !embed.hasPrefix("![["), let close = embed.range(of: "](") {
            let label = embed[..<close.lowerBound].dropFirst(2).prefix { $0 != "|" }.trimmingCharacters(in: .whitespaces)
            if !label.isEmpty { return label }
        }
        if ImageEmbed.isWeb(source) { return URL(string: source)?.host() ?? "Picture" }
        return ((source.removingPercentEncoding ?? source) as NSString).lastPathComponent
    }

    /// A plain vault-relative Markdown path, as core's isSafeNoteDirectivePath.
    private static func isSafe(path: String) -> Bool {
        guard path.count <= 512, !path.hasPrefix("/"), !path.contains("\\"),
              path.range(of: #"^[A-Za-z]:"#, options: .regularExpression) == nil else { return false }
        let segments = path.components(separatedBy: "/")
        return !segments.contains { $0.isEmpty || $0 == "." || $0 == ".." } && path.lowercased().hasSuffix(".md")
    }
}
