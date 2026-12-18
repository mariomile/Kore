import Foundation
import libxml2

/// A web page's article as Markdown, with its byline: Tauri's
/// article-text.ts without Defuddle. The article is the page's `article` (the
/// longest), else its `main`, else its body, with menus, forms and lists of
/// links left out; the Markdown is core's html-to-markdown-render.ts.
struct ArticleText: Equatable {
    var author: String?
    /// As the page states it (usually an ISO date).
    var published: String?
    var markdown: String

    /// Pages shorter than this are a wall (sign-in, "enable JavaScript").
    private static let shortest = 200

    /// Nil when the page has no readable text. `charset` is the one the
    /// server named; without one the page says, or it is UTF-8.
    init?(html: Data, charset: String?, url: URL) {
        guard let page = HTMLNode.parse(html, charset: charset) else { return nil }
        let meta = Meta(page)
        author = meta.author
        published = meta.published
        markdown = HTMLMarkdown(base: url, title: meta.title, isWiki: Self.isWiki(page)).render(Self.article(in: page))
        if markdown.count < Self.shortest { return nil }
    }

    /// Whether MediaWiki served the page.
    private static func isWiki(_ page: HTMLNode) -> Bool {
        !page.all { $0.tag == "meta" && $0.attributes["name"]?.lowercased() == "generator" && $0.attributes["content"]?.hasPrefix("MediaWiki") == true }.isEmpty
    }

    private static func article(in page: HTMLNode) -> HTMLNode {
        let articles = page.all { $0.tag == "article" }.map { (node: $0, length: $0.text.count) }
        if let longest = articles.max(by: { $0.length < $1.length }), longest.length >= shortest { return longest.node }
        return page.first { $0.tag == "main" || $0.attributes["role"] == "main" } ?? page.first { $0.tag == "body" } ?? page
    }

    /// The title, author and date a page states: its meta tags, then its JSON-LD.
    private struct Meta {
        var title: String?
        var author: String?
        var published: String?

        init(_ page: HTMLNode) {
            var tags: [String: String] = [:]
            for node in page.all({ $0.tag == "meta" }) {
                guard let key = (node.attributes["property"] ?? node.attributes["name"] ?? node.attributes["itemprop"])?.lowercased(),
                      let value = node.attributes["content"].flatMap(Self.clean), tags[key] == nil else { continue }
                tags[key] = value
            }
            var linked: (author: String?, published: String?) = (nil, nil)
            for script in page.all({ $0.tag == "script" && $0.attributes["type"]?.lowercased() == "application/ld+json" }) {
                guard let json = try? JSONSerialization.jsonObject(with: Data(script.rawText.utf8)) else { continue }
                Self.read(json, into: &linked)
            }
            func tag(_ keys: String...) -> String? { keys.lazy.compactMap { tags[$0] }.first }
            title = tag("og:title", "twitter:title") ?? page.first { $0.tag == "title" }.flatMap { Self.clean($0.text) }
            // `article:author` is often the author's page rather than a name.
            author = [tag("author"), linked.author, tag("article:author", "parsely-author", "dc.creator")]
                .lazy.compactMap { $0 }.first { !$0.hasPrefix("http") }
            published = tag("article:published_time", "datepublished", "date", "parsely-pub-date", "dc.date")
                ?? linked.published ?? page.first { $0.tag == "time" && $0.attributes["datetime"] != nil }?.attributes["datetime"]
        }

        private static func clean(_ text: String) -> String? {
            let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return line.isEmpty ? nil : line
        }

        private static func read(_ json: Any, into found: inout (author: String?, published: String?)) {
            if let list = json as? [Any] { return list.forEach { read($0, into: &found) } }
            guard let object = json as? [String: Any] else { return }
            if let graph = object["@graph"] { read(graph, into: &found) }
            guard let published = object["datePublished"] as? String else { return }
            found.published = found.published ?? published
            let authors = (object["author"] as? [Any]) ?? [object["author"]].compactMap { $0 }
            let names = authors.compactMap { ($0 as? [String: Any])?["name"] as? String ?? $0 as? String }.compactMap(clean)
            if found.author == nil, !names.isEmpty { found.author = names.joined(separator: ", ") }
        }
    }
}

/// A page read into plain values. libxml2 (part of iOS and macOS) does the
/// parsing: Foundation has no HTML parser on iOS.
indirect enum HTMLNode {
    case text(String)
    case element(tag: String, attributes: [String: String], children: [HTMLNode])

    var tag: String { if case .element(let tag, _, _) = self { tag } else { "" } }
    var attributes: [String: String] { if case .element(_, let attributes, _) = self { attributes } else { [:] } }
    var children: [HTMLNode] { if case .element(_, _, let children) = self { children } else { [] } }

    /// Every word inside, scripts and styles included.
    var rawText: String {
        if case .text(let text) = self { return text }
        return children.map(\.rawText).joined()
    }

    /// The words a reader sees.
    var text: String {
        if case .text(let text) = self { return text }
        return HTMLMarkdown.skipped.contains(tag) ? "" : children.map(\.text).joined()
    }

    /// The words a reader sees, each block on a line of its own.
    var lines: String {
        func written(_ node: HTMLNode) -> String {
            if case .text(let text) = node { return text.replacing(/\s+/, with: " ") }
            if HTMLMarkdown.skipped.contains(node.tag) || HTMLMarkdown.furniture.contains(node.tag) { return "" }
            let inside = node.children.map(written).joined()
            return node.tag == "br" || HTMLMarkdown.blocks.contains(node.tag) ? "\n" + inside + "\n" : inside
        }
        return written(self).components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    func all(_ matches: (HTMLNode) -> Bool) -> [HTMLNode] {
        (matches(self) ? [self] : []) + children.flatMap { $0.all(matches) }
    }

    func first(_ matches: (HTMLNode) -> Bool) -> HTMLNode? {
        if matches(self) { return self }
        for child in children { if let found = child.first(matches) { return found } }
        return nil
    }

    static func parse(_ html: Data, charset: String?) -> HTMLNode? {
        let charset = charset ?? (String(data: html, encoding: .utf8) == nil ? nil : "utf-8")
        let options = HTML_PARSE_RECOVER.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue | HTML_PARSE_NONET.rawValue
        return html.withUnsafeBytes { bytes in
            guard let document = htmlReadMemory(bytes.bindMemory(to: CChar.self).baseAddress, Int32(bytes.count), nil, charset, Int32(options)) else { return nil }
            defer { xmlFreeDoc(document) }
            return xmlDocGetRootElement(document).flatMap { read($0, depth: 0) }
        }
    }

    /// Pages nested deeper than this are broken markup, not writing.
    private static let deepest = 64

    private static func read(_ node: xmlNodePtr, depth: Int) -> HTMLNode? {
        switch node.pointee.type {
        case XML_TEXT_NODE, XML_CDATA_SECTION_NODE:
            return node.pointee.content.map { .text(String(cString: $0)) }
        case XML_ELEMENT_NODE:
            guard depth < deepest else { return nil }
            var attributes: [String: String] = [:]
            var attribute = node.pointee.properties
            while let current = attribute {
                if let value = xmlNodeListGetString(node.pointee.doc, current.pointee.children, 1) {
                    attributes[String(cString: current.pointee.name).lowercased()] = String(cString: value)
                    xmlFree(value)
                }
                attribute = current.pointee.next
            }
            var children: [HTMLNode] = []
            var child = node.pointee.children
            while let current = child {
                if let read = read(current, depth: depth + 1) { children.append(read) }
                child = current.pointee.next
            }
            return .element(tag: String(cString: node.pointee.name).lowercased(), attributes: attributes, children: children)
        default:
            return nil
        }
    }
}

/// GitHub-flavored Markdown from a page's nodes, core's html-to-markdown-render.ts.
struct HTMLMarkdown {
    let base: URL
    /// The page's title: the note already has it, so its heading is left out.
    var title: String?
    var isWiki = false

    static let skipped: Set<String> = ["script", "style", "noscript", "iframe", "svg", "canvas", "template", "video", "audio", "object", "embed", "head"]
    /// Page furniture around the article.
    static let furniture: Set<String> = ["nav", "aside", "footer", "form", "button", "dialog"]
    static let blocks: Set<String> = ["address", "article", "aside", "blockquote", "dd", "div", "dl", "dt", "figcaption", "figure", "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr", "li", "main", "nav", "ol", "p", "pre", "section", "table", "tbody", "td", "tfoot", "th", "thead", "tr", "ul"]

    func render(_ node: HTMLNode) -> String { fragment([node]) }

    /// MediaWiki's notices about the page, "[edit]" links, page footer and
    /// what it leaves out of print (other sites mark real text `noprint`).
    private static let wikiFurniture: Set<String> = ["ambox", "mw-editsection", "mw-jump-link", "navbox", "printfooter", "noprint"]

    private func isPageNotice(_ node: HTMLNode) -> Bool {
        isWiki && node.attributes["class"]?.split(whereSeparator: \.isWhitespace).contains { Self.wikiFurniture.contains(String($0)) } ?? false
    }

    private func isLeftOut(_ node: HTMLNode) -> Bool {
        if Self.skipped.contains(node.tag) || Self.furniture.contains(node.tag) || isPageNotice(node) { return true }
        if node.attributes["hidden"] != nil || node.attributes["aria-hidden"] == "true" { return true }
        return (node.tag == "ul" || node.tag == "div") && isLinkList(node)
    }

    /// A menu or a "related" block: several links and hardly a word outside them.
    private func isLinkList(_ node: HTMLNode) -> Bool {
        let links = node.all { $0.tag == "a" }
        guard links.count > 3 else { return false }
        let words = node.text.filter { !$0.isWhitespace }.count
        let linked = links.reduce(0) { $0 + $1.text.filter { !$0.isWhitespace }.count }
        return words > 0 && linked * 10 > words * 9
    }

    private func isBlock(_ node: HTMLNode) -> Bool {
        Self.blocks.contains(node.tag) || node.children.contains(where: isBlock)
    }

    private func fragment(_ nodes: [HTMLNode]) -> String {
        var written: [String] = [], run: [HTMLNode] = []
        func flush() {
            let text = Self.trimmed(inline(run))
            run = []
            if !text.isEmpty { written.append(text) }
        }
        for node in nodes where !isLeftOut(node) {
            if isBlock(node) {
                flush()
                let text = block(node).trimmingCharacters(in: .newlines)
                if !text.isEmpty { written.append(text) }
            } else {
                run.append(node)
            }
        }
        flush()
        return written.joined(separator: "\n\n")
    }

    private func block(_ node: HTMLNode) -> String {
        switch node.tag {
        case "h1", "h2", "h3", "h4", "h5", "h6":
            let heading = Self.trimmed(inline(node.children))
            if heading.isEmpty || (node.tag == "h1" && isTitle(node)) { return "" }
            return String(repeating: "#", count: Int(node.tag.suffix(1)) ?? 1) + " " + heading
        case "p", "dt", "figcaption":
            return Self.trimmed(inline(node.children))
        case "blockquote":
            let inside = fragment(node.children)
            return inside.isEmpty ? "" : inside.components(separatedBy: "\n").map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n")
        case "pre": return code(node)
        case "ul", "ol": return list(node, depth: 0)
        case "hr": return "---"
        case "table": return table(node)
        default: return fragment(node.children)
        }
    }

    private func isTitle(_ heading: HTMLNode) -> Bool {
        guard let title else { return false }
        let words = heading.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.isEmpty || title.localizedCaseInsensitiveContains(words)
    }

    private func list(_ node: HTMLNode, depth: Int) -> String {
        node.children.filter { $0.tag == "li" }.enumerated().map { index, item in
            let nested = item.children.filter { $0.tag == "ul" || $0.tag == "ol" }
            let head = Self.trimmed(inline(item.children.filter { $0.tag != "ul" && $0.tag != "ol" && !isLeftOut($0) }))
            if head.isEmpty, nested.isEmpty { return "" }
            let line = String(repeating: "  ", count: depth) + (node.tag == "ol" ? "\(index + 1). " : "- ") + head
            return ([line] + nested.map { list($0, depth: depth + 1) }.filter { !$0.isEmpty }).joined(separator: "\n")
        }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private func code(_ node: HTMLNode) -> String {
        let code = node.children.first { $0.tag == "code" }
        let language = code?.attributes["class"]?.firstMatch(of: /(?:^|\s)(?:language|lang)-([\w+-]+)/).map { String($0.output.1) } ?? ""
        let text = (code ?? node).rawText.trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
        let fence = Self.fence(for: text, least: 3)
        return "\(fence)\(language)\n\(text)\n\(fence)"
    }

    private func table(_ node: HTMLNode) -> String {
        let rows = node.all { $0.tag == "tr" }.map { row in
            row.children.filter { $0.tag == "td" || $0.tag == "th" }.map {
                Self.trimmed(inline($0.children)).replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\\\n", with: " ").replacingOccurrences(of: "\n", with: " ")
            }
        }.filter { !$0.isEmpty }
        guard let width = rows.map(\.count).max() else { return "" }
        var lines = rows.map { "| " + ($0 + Array(repeating: "", count: width - $0.count)).joined(separator: " | ") + " |" }
        lines.insert("| " + Array(repeating: "---", count: width).joined(separator: " | ") + " |", at: 1)
        return lines.joined(separator: "\n")
    }

    // MARK: Inline

    private func inline(_ nodes: [HTMLNode]) -> String {
        var out = ""
        for node in nodes where !Self.skipped.contains(node.tag) && !isPageNotice(node) {
            var piece = inline(node)
            if out.hasSuffix(" "), node.tag != "code" { piece = String(piece.drop { $0 == " " }) }
            out += piece
        }
        return out
    }

    private func inline(_ node: HTMLNode) -> String {
        if case .text(let text) = node {
            return text.replacing(/[\\`*_\[\]~]/) { "\\" + $0.output }.replacing(/[ \t\n\r\f]+/, with: " ")
        }
        switch node.tag {
        case "br": return "\\\n"
        case "strong", "b": return wrapped(node, "**")
        case "em", "i": return wrapped(node, "*")
        case "del", "s", "strike": return wrapped(node, "~~")
        case "code":
            let text = node.rawText
            if text.isEmpty { return "" }
            let fence = Self.fence(for: text, least: 1)
            return fence + (text.hasPrefix("`") || text.hasSuffix("`") ? " \(text) " : text) + fence
        case "a":
            let label = Self.trimmed(inline(node.children))
            guard let address = address(node.attributes["href"], schemes: ["http", "https", "mailto"]) else { return label }
            // A picture that opens its own file page is the picture.
            if label.wholeMatch(of: /!\[[^\]]*\]\([^)]*\)/) != nil { return label }
            return label.isEmpty ? "" : "[\(label)](\(address))"
        case "img":
            guard let address = address(node.attributes["src"], schemes: ["http", "https"]) else { return "" }
            let alt = (node.attributes["alt"] ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return "![\(alt)](\(address))"
        default:
            return isBlock(node) ? fragment([node]) : inline(node.children)
        }
    }

    private func wrapped(_ node: HTMLNode, _ mark: String) -> String {
        let inside = Self.trimmed(inline(node.children))
        return inside.isEmpty ? "" : mark + inside + mark
    }

    /// A link's address on the page it is on; nil for one Markdown must not carry.
    private func address(_ value: String?, schemes: [String]) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty,
              let url = URL(string: value, relativeTo: base)?.absoluteURL, let scheme = url.scheme?.lowercased(), schemes.contains(scheme) else { return nil }
        return SourceNote.destination(url.absoluteString)
    }

    /// Without the space and the line breaks (`\\` at a line's end) around it.
    private static func trimmed(_ text: String) -> String {
        text.replacing(/^(?:\\\n|\s)+/, with: "").replacing(/(?:\\\n|\s)+$/, with: "")
    }

    private static func fence(for text: String, least: Int) -> String {
        let longest = text.matches(of: /`+/).map(\.output.count).max() ?? 0
        return String(repeating: "`", count: max(least, longest + 1))
    }
}
