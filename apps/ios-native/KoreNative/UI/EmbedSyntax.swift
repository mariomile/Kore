import Foundation

/// The Markdown shapes behind the editor's embeds, read from the raw note
/// (the file never changes): a note embedded by `![[Note#Heading]]`, the
/// ` ```embed ` fence, a pasted `<iframe>`, a ` ```mermaid ` fence, a sub
/// page and a YouTube link. Foundation only, as `EditorSyntax`; each rule
/// follows its Tauri source (named at the rule).
enum EmbedSyntax {
    // MARK: Note embeds

    /// A note embedded in another: `![[Note]]`, `![[Note#Heading]]`,
    /// `![[Note#^block]]` (D/editor/resolve-wiki-embed.ts, core note-transclusion.ts).
    struct NoteEmbed: Equatable {
        let target: String
        /// The heading, or `^id` for a block; nil for the whole note.
        let heading: String?
    }

    /// What `![[target]]` points at: a picture, another file, or a note.
    enum WikiKind { case image, file, note }

    static func wikiKind(_ target: String) -> WikiKind {
        let file = target.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? target
        let ext = (file as NSString).pathExtension.lowercased()
        if ImageEmbed.extensions.contains(ext) { return .image }
        // A dot inside a title ("v1.2 plan") is not an extension.
        if ext.isEmpty || ext == "md" || ext == "markdown" || ext.count > 5 || ext.contains(" ") { return .note }
        return .file
    }

    /// The embed a paragraph is, when it is one `![[...]]` (not a picture or a file).
    static func noteEmbed(_ line: String) -> NoteEmbed? {
        guard let inner = wikiEmbedInner(line), case let (target, heading) = split(inner), wikiKind(target) == .note else { return nil }
        return NoteEmbed(target: target, heading: heading)
    }

    /// A file in the vault embedded on its own line, and what it is called:
    /// the words its author gave it, else its own name.
    struct FileEmbed: Equatable {
        let path: String
        let name: String

        init(path: String, words: String?) {
            self.path = path
            let given = words?.trimmingCharacters(in: .whitespaces) ?? ""
            name = given.isEmpty ? (path as NSString).lastPathComponent : given
        }
    }

    /// The file a paragraph embeds when it is one `![[x.pdf|Paper]]`, or one
    /// `![Paper](assets/x.pdf)` (an attachment that is no picture, never an
    /// address on the web).
    static func fileEmbed(_ line: String) -> FileEmbed? {
        if let inner = wikiEmbedInner(line), case let (target, _) = split(inner), wikiKind(target) == .file {
            let parts = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            return FileEmbed(path: target, words: parts.count > 1 ? String(parts[1]) : nil)
        }
        return markdownFile(line)
    }

    private static let markdownEmbed = try! NSRegularExpression(pattern: #"^!\[([^\]\n]*)\]\((?:<([^<>\n]+)>|([^()\s<>]+))\)$"#)

    private static func markdownFile(_ line: String) -> FileEmbed? {
        guard line.contains("](") else { return nil }
        let text = line.trimmingCharacters(in: .whitespaces) as NSString
        guard let match = markdownEmbed.firstMatch(in: text as String, range: NSRange(location: 0, length: text.length)) else { return nil }
        let typed = text.substring(with: match.range(at: match.range(at: 2).location == NSNotFound ? 3 : 2))
        let path = typed.removingPercentEncoding ?? typed
        guard path.range(of: #"^([A-Za-z][A-Za-z0-9+.-]*:|//)"#, options: .regularExpression) == nil, wikiKind(path) == .file else { return nil }
        return FileEmbed(path: path, words: text.substring(with: match.range(at: 1)))
    }

    /// `![[Projects.base#View]]`: the base and the view it names.
    static func baseEmbed(_ line: String) -> (target: String, view: String?)? {
        guard let inner = wikiEmbedInner(line) else { return nil }
        let (target, view) = split(inner)
        return target.lowercased().hasSuffix(".base") ? (target, view) : nil
    }

    /// Every note `![[...]]` in a body, in order, as core's
    /// `parseNoteTransclusions`: anywhere in a line, never in code, pictures
    /// and other files left out. Tauri's note pane draws these under the editor.
    static func noteEmbeds(in markdown: String) -> [NoteEmbed] {
        guard markdown.contains("![[") else { return [] }
        let code = #"```[\s\S]*?```|`[^`\n]*`"#
        let text = markdown.contains("`") ? markdown.replacingOccurrences(of: code, with: "", options: .regularExpression) : markdown
        let ns = text as NSString
        return embedPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            let (target, heading) = split(ns.substring(with: match.range(at: 1)))
            guard !target.isEmpty, wikiKind(target) == .note else { return nil }
            return NoteEmbed(target: target, heading: heading)
        }
    }

    private static let embedPattern = try! NSRegularExpression(pattern: #"!\[\[([^\]\n]+)\]\]"#)

    private static func wikiEmbedInner(_ line: String) -> String? {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("![["), text.hasSuffix("]]"), text.count > 5 else { return nil }
        let inner = String(text.dropFirst(3).dropLast(2))
        guard !inner.contains("]") && !inner.contains("[") else { return nil }
        return inner
    }

    private static func split(_ inner: String) -> (String, String?) {
        let unaliased = (inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? inner)
            .trimmingCharacters(in: .whitespaces)
        guard let hash = unaliased.firstIndex(of: "#") else { return (unaliased, nil) }
        let target = unaliased[..<hash].trimmingCharacters(in: .whitespaces)
        let heading = unaliased[unaliased.index(after: hash)...].trimmingCharacters(in: .whitespaces)
        return (target, heading.isEmpty ? nil : heading)
    }

    /// The Markdown of an embed's note, as core's `transclusionMarkdown`:
    /// the body (frontmatter and block ids gone), the section under a
    /// heading, or the block a `^id` ends. Nil when the heading or block is
    /// not in the note.
    static func transclusion(_ source: String, heading: String?) -> String? {
        let body = NoteText.splitFrontmatter(source).1
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let heading else { return withoutBlockIds(lines).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }
        if heading.hasPrefix("^") {
            let id = String(heading.dropFirst())
            guard let at = lines.firstIndex(where: { blockId($0) == id }) else { return nil }
            return withoutBlockIds(blockLines(lines, at: at)).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let wanted = fold(heading)
        var start: Int?, level = 0, fenced = false
        for (i, line) in lines.enumerated() {
            if line.hasPrefix("```") { fenced.toggle() }
            guard !fenced, let m = line.range(of: #"^#{1,6}(?= )"#, options: .regularExpression) else { continue }
            let l = line[m].count
            if let s = start {
                if l <= level { return withoutBlockIds(Array(lines[s..<i])).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }
            } else if fold(String(line.dropFirst(l + 1))) == wanted {
                start = i
                level = l
            }
        }
        guard let start else { return nil }
        return withoutBlockIds(Array(lines[start...])).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func fold(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// The `^id` a line ends with.
    static func blockId(_ line: String) -> String? {
        guard let r = line.range(of: #"(?:^|\s)\^([A-Za-z0-9-]+)\s*$"#, options: .regularExpression) else { return nil }
        return String(line[r]).trimmingCharacters(in: .whitespaces).dropFirst().description
    }

    private static func withoutBlockIds(_ lines: [String]) -> [String] {
        lines.map { $0.replacingOccurrences(of: #"\s+\^[A-Za-z0-9-]+\s*$"#, with: "", options: .regularExpression) }
    }

    /// The line `at`, with the deeper lines under it when it is a list item
    /// (BlockModel.subtreeEnd: blank lines inside the item come along).
    private static func blockLines(_ lines: [String], at: Int) -> [String] {
        let end = BlockModel.isItem(lines[at]) ? BlockModel.subtreeEnd(lines, at) : at + 1
        return Array(lines[at..<end])
    }

    // MARK: The embed fence

    /// One ` ```embed ` fence (D/editor/use-embed-slash-items.ts, core embed-block.ts):
    /// a URL, then optionally `layout: compact|card|large`, or raw HTML.
    enum Embed: Equatable {
        case url(String, layout: Layout)
        case html(String)
    }

    enum Layout: String { case compact, card, large }

    static let maxHTML = 20_000

    static func embedFence(_ body: String) -> Embed? {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("<") { return text.count > maxHTML ? nil : .html(text) }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.count <= 2, !lines[0].contains(where: \.isWhitespace),
              let url = URL(string: lines[0]), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        var layout = Layout.card
        if lines.count == 2 {
            guard let m = lines[1].range(of: #"^layout:\s*(\w+)$"#, options: .regularExpression),
                  let named = Layout(rawValue: String(lines[1][m]).replacingOccurrences(of: "layout:", with: "").trimmingCharacters(in: .whitespaces)) else { return nil }
            layout = named
        }
        return .url(lines[0], layout: layout)
    }

    /// The fence body for the slash menu's rows: the URL placeholder and the iframe.
    static let urlFence = "```embed\nhttps://\n```"
    static let htmlFence = "```embed\n<iframe src=\"https://\" width=\"100%\" height=\"400\"></iframe>\n```"

    // MARK: Iframes

    /// A pasted `<iframe>`: only one that loads an https page (core iframe-embed.ts).
    struct Iframe: Equatable {
        let url: String
        let title: String?
        let height: CGFloat?

        /// What the frame calls itself, else its site.
        var name: String { title ?? URL(string: url)?.host?.replacingOccurrences(of: "www.", with: "") ?? url }

        /// The room its page takes in a `width` wide column: its own height, else 16:9.
        func height(in width: CGFloat) -> CGFloat { height ?? (width * 9 / 16).rounded() }
    }

    static func iframe(_ line: String) -> Iframe? {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let m = text.range(of: #"^<iframe\b([^>]*)>\s*</iframe>$"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let attrs = String(text[m]).replacingOccurrences(of: #"^<iframe\b|>\s*</iframe>$"#, with: "", options: [.regularExpression, .caseInsensitive])
        func attribute(_ name: String) -> String? {
            guard let r = attrs.range(of: "\\b\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')", options: [.regularExpression, .caseInsensitive]) else { return nil }
            let found = String(attrs[r])
            let value = found.drop { $0 != "=" }.dropFirst().trimmingCharacters(in: .whitespaces).dropFirst().dropLast()
            return value.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'").trimmingCharacters(in: .whitespaces)
        }
        guard let src = attribute("src"), let url = URL(string: src), url.scheme?.lowercased() == "https", url.host != nil else { return nil }
        let title = attribute("title").flatMap { $0.isEmpty ? nil : $0 }
        let height = attribute("height").flatMap { $0.range(of: #"^\d+(px)?$"#, options: .regularExpression) != nil ? Double($0.replacingOccurrences(of: "px", with: "")) : nil }
            .flatMap { $0 > 0 && $0 <= 1200 ? CGFloat($0) : nil }
        return Iframe(url: url.absoluteString, title: title, height: height)
    }

    // MARK: Mermaid

    static func isMermaidFence(_ opener: String) -> Bool {
        opener.trimmingCharacters(in: .whitespaces).lowercased() == "```mermaid"
    }

    // MARK: Math

    static func isMathFence(_ opener: String) -> Bool {
        opener.trimmingCharacters(in: .whitespaces) == "```math"
    }

    // MARK: Cards

    /// A fence drawn as a card (a diagram, a formula, a type's view, an embed), not as code.
    static func isCardFence(_ opener: String) -> Bool {
        isMermaidFence(opener) || isMathFence(opener) || ["```collection", "```embed"].contains(opener.trimmingCharacters(in: .whitespaces))
    }

    // MARK: Sub pages

    /// A page is a list item whose first line ends with `^page-xxxxxx`
    /// (core sub-page.ts); the item's deeper lines are its content.
    static func pageId(_ line: String) -> String? {
        guard line.range(of: #"^\s*([-*+]|\d+\.) "#, options: .regularExpression) != nil,
              let id = blockId(line), id.hasPrefix("page-"), id.count > 5 else { return nil }
        return id
    }

    static func newPageId() -> String {
        let chars = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return "page-" + String((0..<6).map { _ in chars.randomElement()! })
    }

    /// The card's title: the first line without its list marker, task box and id, as plain words.
    static func pageTitle(_ line: String) -> String {
        var text = line.replacingOccurrences(of: #"\s+\^[A-Za-z0-9-]+\s*$"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"^\s*([-*+]|\d+\.) (\#(TaskMarks.box) )?"#, with: "", options: .regularExpression)
        return plain(text)
    }

    /// Two lines of what the children say: text only, joined by a middle dot.
    static func pagePreview(_ children: [String]) -> String {
        let text = children
            .map { $0.replacingOccurrences(of: #"^\s*([-*+]|\d+[.)])\s+(\#(TaskMarks.box)\s+)?|^\s*#{1,6}\s+|^\s*>\s?"#, with: "", options: .regularExpression) }
            .map { plain($0.replacingOccurrences(of: #"\s+\^[A-Za-z0-9-]+\s*$"#, with: "", options: .regularExpression)) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        return text.count <= 140 ? text : String(text.prefix(140)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Inline Markdown as a reader sees it.
    static func plain(_ text: String) -> String {
        var s = InlineEmbeds.reading(text)
        s = s.replacingOccurrences(of: #"\[\[([^\[\]|]+)\|([^\[\]]*)\]\]"#, with: "$2", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\[\[([^\[\]]+)\]\]"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)\s]*(?:\s+"[^"]*")?\)"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\*\*|__|~~|[*`]"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespaces)
    }

    // MARK: YouTube

}
