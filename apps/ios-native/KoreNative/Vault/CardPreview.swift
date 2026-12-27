import Foundation

/// What a note's card shows in the grid, as Kore's NoteCardPreview reads the
/// source: frontmatter, the leading H1 and a leading or trailing tag-only
/// line go; the rest is cut at a block boundary once it passes ~400
/// characters and kept as blocks to draw (paragraphs, headings, lists,
/// tasks, quotes, tables, X posts). The first raster image becomes the
/// card's picture; an X avatar (`![|40](…)`) never does.
struct CardPreview: Equatable {
    enum Block: Equatable {
        case heading(String)
        case paragraph(String)
        case bullet(String)
        case task(String, done: Bool)
        case quote(String)
        case table([[String]])
        /// A captured X post: byline, then its quoted words.
        case post(name: String, handle: String, date: String, avatar: String?, words: [String])
        /// A bare URL on its own line.
        case link(String)
    }

    var picture: String?
    var blocks: [Block]
    /// A private note's card asks the web nothing about its links.
    var isPrivate = false

    static let budget = 400

    static func make(_ source: String) -> CardPreview {
        var lines = String(NoteText.splitFrontmatter(source).1).components(separatedBy: "\n")
        // The leading H1 is the card's title.
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        if let first = lines.first, first.hasPrefix("# ") { lines.removeFirst() }
        // A tag-only first or last line is filing, not content.
        func tagOnly(_ line: String) -> Bool {
            let words = line.split(separator: " ")
            return !words.isEmpty && words.allSatisfy { $0.hasPrefix("#") && $0.count > 1 && !$0.hasPrefix("##") }
        }
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty || tagOnly(first) { lines.removeFirst() }
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty || tagOnly(last) { lines.removeLast() }

        var picture: String?
        var blocks: [Block] = []
        var used = 0
        var index = 0
        var fenced = false
        var comment = false
        while index < lines.count {
            let raw = lines[index]
            let line = raw.trimmingCharacters(in: .whitespaces)
            index += 1
            // Noise: code, comments, Templater, HTML, rules, link definitions.
            if line.hasPrefix("```") || line.hasPrefix("~~~") { fenced.toggle(); continue }
            if fenced { continue }
            if line.hasPrefix("%%") || line.hasPrefix("<!--") {
                let closes = line.count > 2 && (line.dropFirst(2).contains("%%") || line.contains("-->"))
                if !closes { comment = true }
                continue
            }
            if comment { if line.contains("%%") || line.contains("-->") { comment = false }; continue }
            if line.isEmpty || line.hasPrefix("<%") || line.hasPrefix("<") && line.hasSuffix(">") { continue }
            if line.range(of: #"^(-{3,}|\*{3,}|_{3,})$"#, options: .regularExpression) != nil { continue }
            if line.range(of: #"^\[[^\]]+\]:\s"#, options: .regularExpression) != nil { continue }

            // A shared X post keeps itself in the comment after its address.
            if line.hasPrefix("!["), line.hasSuffix("-->"), let post = PostSnapshot.of(line: line, url: "", remote: false) {
                blocks.append(.post(name: post.name, handle: post.handle ?? "", date: post.created.map { PostSnapshot.dateLabel($0) } ?? "", avatar: nil,
                                    words: post.text.split(separator: "\n").map(String.init)))
                used += post.name.count + post.text.count
                if used >= budget { break }
                continue
            }

            // The first raster image is the picture; images draw nowhere else.
            let images = Self.images(in: line)
            if picture == nil, let first = images.first(where: { !$0.sized }) { picture = first.source }

            if line.hasPrefix("|") {
                var rows: [[String]] = []
                var at = index - 1
                while at < lines.count, lines[at].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    let row = lines[at].trimmingCharacters(in: .whitespaces)
                    at += 1
                    if row.range(of: #"^\|[\s:|-]+\|?$"#, options: .regularExpression) != nil { continue }
                    rows.append(row.trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) })
                }
                index = at
                if !rows.isEmpty { blocks.append(.table(rows)); used += rows.joined().joined().count }
            } else if let post = Self.post(line) {
                var words: [String] = []
                while index < lines.count {
                    let next = lines[index].trimmingCharacters(in: .whitespaces)
                    guard next.hasPrefix(">") || next.isEmpty && index + 1 < lines.count && lines[index + 1].trimmingCharacters(in: .whitespaces).hasPrefix(">") else { break }
                    index += 1
                    let text = String(next.drop(while: { $0 == ">" || $0 == " " }))
                    if picture == nil, let image = Self.images(in: text).first { picture = image.source }
                    let clean = Self.stripImages(text).trimmingCharacters(in: .whitespaces)
                    if !clean.isEmpty { words.append(clean) }
                }
                blocks.append(.post(name: post.name, handle: post.handle, date: post.date, avatar: post.avatar, words: words))
                used += post.name.count + words.joined().count
            } else {
                let text = Self.stripImages(line).trimmingCharacters(in: .whitespaces)
                if text.isEmpty || text.hasPrefix("![[") { continue }
                let block: Block
                if let match = text.range(of: #"^[-*+] \#(TaskMarks.box) "#, options: .regularExpression) {
                    block = .task(String(text[match.upperBound...]).replacingOccurrences(of: "^#{1,6} ", with: "", options: .regularExpression), done: TaskMarks.closed(in: text[match]))
                } else if let match = text.range(of: #"^([-*+]|\d+[.)]) "#, options: .regularExpression) {
                    let rest = String(text[match.upperBound...])
                    let title = rest.range(of: #"^#{1,6} "#, options: .regularExpression)
                    block = title.map { .heading(String(rest[$0.upperBound...])) } ?? (Self.bareURL(rest) ? .link(rest) : .bullet(rest))
                } else if text.hasPrefix(">") {
                    let rest = String(text.drop(while: { $0 == ">" || $0 == " " }))
                    // A callout's `[!type]` marker is not words.
                    let words = rest.replacingOccurrences(of: #"^\[![^\]]+\][+-]?\s*"#, with: "", options: .regularExpression)
                    if words.isEmpty { continue }
                    block = .quote(words)
                } else if let match = text.range(of: #"^#{1,6} "#, options: .regularExpression) {
                    block = .heading(String(text[match.upperBound...]))
                } else if Self.bareURL(text) {
                    block = .link(text)
                } else {
                    block = .paragraph(text)
                }
                blocks.append(block)
                used += text.count
            }
            // Cut at a block boundary once past the budget.
            if used >= budget, index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).isEmpty { break }
            if used >= budget + 200 { break }
        }
        return CardPreview(picture: picture, blocks: blocks, isPrivate: NoteText.isPrivate(source))
    }

    // MARK: Pieces

    private static let imagePattern = try! NSRegularExpression(pattern: #"!\[([^\]]*)\]\(<?([^)>\s]+)>?(?:\s+"[^"]*")?\)|!\[\[([^\]|]+)(\|[^\]]*)?\]\]"#)
    private static let raster: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic"]

    /// The raster images on a line; `sized` marks a `![|40]` thumbnail
    /// (an X avatar), which never becomes the card's picture.
    static func images(in line: String) -> [(source: String, sized: Bool)] {
        let ns = line as NSString
        return imagePattern.matches(in: line, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            let markdown = m.range(at: 2).location != NSNotFound
            let source = ns.substring(with: m.range(at: markdown ? 2 : 3))
            let label = markdown ? ns.substring(with: m.range(at: 1)) : (m.range(at: 4).location != NSNotFound ? ns.substring(with: m.range(at: 4)) : "")
            let ext = ((source.split(separator: "?").first.map(String.init) ?? source) as NSString).pathExtension.lowercased()
            guard raster.contains(ext) else { return nil }
            return (source, label.range(of: #"\|\s*\d+"#, options: .regularExpression) != nil)
        }
    }

    static func stripImages(_ line: String) -> String {
        imagePattern.stringByReplacingMatches(in: line, range: NSRange(location: 0, length: (line as NSString).length), withTemplate: "")
            .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
    }

    static func bareURL(_ text: String) -> Bool {
        text.range(of: #"^https?://\S+$"#, options: .regularExpression) != nil
    }

    private static let postPattern = try! NSRegularExpression(pattern: #"^[-*] (?:!\[[^\]]*\]\(<?([^)>\s]+)>?\)\s*)?\*\*([^*]+)\*\*\s+\[@([A-Za-z0-9_]+)\]\([^)]*\)(?:\s+\[([^\]]+)\]\([^)]*\))?"#)

    /// A captured X post's first line: `- ![|40](avatar) **Name** [@handle](…) [8 Dec 2026](…) [[X posts]]`.
    static func post(_ line: String) -> (name: String, handle: String, date: String, avatar: String?)? {
        let ns = line as NSString
        guard let m = postPattern.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
        return (group(2) ?? "", group(3) ?? "", group(4) ?? "", group(1))
    }
}
