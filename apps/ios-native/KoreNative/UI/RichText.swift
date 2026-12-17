#if KORE_MAC
import AppKit
private typealias RichFont = NSFont
#else
import UIKit
private typealias RichFont = UIFont
#endif
import UniformTypeIdentifiers

/// Rich text in and out of a note, which is Markdown on disk.
///
/// In: a copy from Safari, Mail, Notes or Pages arrives as RTF or HTML; its
/// headings, lists, bold, italic, strikethrough, code and links become
/// Markdown. Out: a copy carries the Markdown for apps that read it (Kore,
/// Obsidian), HTML for Mail and Notes, and clean text for Messages, so
/// nobody sees `**` or `- [ ]`.
enum RichText {
    static let markdownType = "net.daringfireball.markdown"

    /// The system pasteboard, read by type on either platform.
    #if KORE_MAC
    typealias Board = NSPasteboard
    #else
    typealias Board = UIPasteboard
    #endif

    // MARK: In

    /// The Markdown a pasteboard's rich text stands for; nil when it holds
    /// Markdown already, no rich text, or text that is all code (a copy
    /// from a code editor pastes as it is).
    @MainActor
    static func markdown(from board: Board) -> String? {
        guard board.data(markdownType) == nil else { return nil }
        let attributed: NSAttributedString?
        // HTML first: it names its headings (`<h2>`), where the RTF the
        // system makes from it only keeps a font size, and not always
        // the heading's. The HTML reader runs WebKit on the main thread:
        // fine for a copied passage; a whole page falls back to the RTF.
        if let html = board.data(UTType.html.identifier), html.count < 400_000 {
            return markdown(html: String(decoding: html, as: UTF8.self))
        } else if let rtf = board.data(UTType.rtf.identifier) {
            attributed = try? NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        } else {
            return nil
        }
        guard let attributed, attributed.length > 0 else { return nil }
        let markdown = markdown(from: attributed)
        return markdown.isEmpty ? nil : markdown
    }

    /// Markdown for copied HTML. Its tables become GFM tables, which the
    /// attributed-string reader would flatten into a paragraph per cell.
    @MainActor
    static func markdown(html: String) -> String? {
        let ns = html as NSString
        let tables = tablePattern.matches(in: html, range: NSRange(location: 0, length: ns.length))
        var parts: [String] = []
        var cursor = 0
        let read: (String) -> String = { piece in
            guard piece.range(of: #"\S"#, options: .regularExpression) != nil,
                  let a = try? NSAttributedString(data: Data(piece.utf8), options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil),
                  a.length > 0 else { return "" }
            return markdown(from: a)
        }
        for table in tables {
            parts.append(read(ns.substring(with: NSRange(location: cursor, length: table.range.location - cursor))))
            parts.append(gfmTable(ns.substring(with: table.range)))
            cursor = NSMaxRange(table.range)
        }
        parts.append(read(ns.substring(from: cursor)))
        let out = parts.map { $0.trimmingCharacters(in: .newlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        return out.isEmpty ? nil : out
    }

    private static let tablePattern = try! NSRegularExpression(pattern: #"<table\b.*?</table>"#, options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let rowPattern = try! NSRegularExpression(pattern: #"<tr\b.*?</tr>"#, options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let cellPattern = try! NSRegularExpression(pattern: #"<t[hd]\b[^>]*>(.*?)</t[hd]>"#, options: [.caseInsensitive, .dotMatchesLineSeparators])

    /// One HTML table as GFM: its first row the header, a separator, the rest.
    static func gfmTable(_ html: String) -> String {
        let ns = html as NSString
        let rows = rowPattern.matches(in: html, range: NSRange(location: 0, length: ns.length)).map { row -> [String] in
            let r = ns.substring(with: row.range) as NSString
            return cellPattern.matches(in: r as String, range: NSRange(location: 0, length: r.length)).map { cell in
                var t = r.substring(with: cell.range(at: 1))
                t = t.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                for (entity, char) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " ")] {
                    t = t.replacingOccurrences(of: entity, with: char)
                }
                return t.replacingOccurrences(of: "|", with: "\\|").components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
            }
        }.filter { !$0.isEmpty }
        guard let width = rows.map(\.count).max(), width > 0 else { return "" }
        let line = { (cells: [String]) in "| " + (cells + Array(repeating: "", count: width - cells.count)).joined(separator: " | ") + " |" }
        var out = [line(rows[0]), "|" + Array(repeating: "---", count: width).joined(separator: "|") + "|"]
        out += rows.dropFirst().map(line)
        return out.joined(separator: "\n")
    }

    /// Markdown for an attributed string, paragraph by paragraph.
    static func markdown(from text: NSAttributedString) -> String {
        let string = text.string as NSString
        let body = bodySize(text)
        if allCode(text) {
            // All monospace: a code block (`<pre>`, a code editor) as a
            // fenced block; one line of code pastes as it is.
            let code = text.string.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .newlines)
            return code.contains("\n") ? "```\n" + code + "\n```" : code
        }
        var blocks: [(text: String, list: Bool)] = []
        var numbers: [Int: Int] = [:]
        string.enumerateSubstrings(in: NSRange(location: 0, length: string.length), options: [.byParagraphs, .substringNotRequired]) { _, range, _, _ in
            guard range.length > 0 else { numbers = [:]; return }
            let style = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            let lists = style?.textLists ?? []
            var content = range
            var digits = false
            if !lists.isEmpty {
                // The list's own marker ("\t•\t", "\t1.\t") is in the text.
                let raw = string.substring(with: range) as NSString
                let marker = raw.range(of: #"^\t?[^\t]{0,8}\t"#, options: .regularExpression)
                if marker.location != NSNotFound {
                    content = NSRange(location: range.location + marker.length, length: range.length - marker.length)
                    digits = raw.substring(with: marker).rangeOfCharacter(from: .decimalDigits) != nil
                }
            }
            let heading = lists.isEmpty ? headingLevel(text, content, body: body) : 0
            let inline = inlineMarkdown(text, content, plain: heading > 0)
                .trimmingCharacters(in: .whitespaces)
            guard !inline.isEmpty else { numbers = [:]; return }
            if heading > 0 {
                blocks.append((String(repeating: "#", count: heading) + " " + inline, false))
                numbers = [:]
            } else if let list = lists.last {
                let depth = lists.count - 1
                let indent = String(repeating: "\t", count: depth)
                if digits || numbered(list) {
                    numbers = numbers.filter { $0.key <= depth }
                    let n = (numbers[depth] ?? 0) + 1
                    numbers[depth] = n
                    blocks.append((indent + "\(n). " + inline, true))
                } else {
                    blocks.append((indent + "- " + inline, true))
                }
            } else {
                blocks.append((inline, false))
                numbers = [:]
            }
        }
        var out = ""
        for (i, block) in blocks.enumerated() {
            if i > 0 { out += block.list && blocks[i - 1].list ? "\n" : "\n\n" }
            out += block.text
        }
        return out
    }

    /// `{decimal}.`, `{lower-alpha})`: the format names the counter.
    private static func numbered(_ list: NSTextList) -> Bool {
        let format = list.markerFormat.rawValue
        return ["decimal", "alpha", "roman", "latin"].contains { format.contains($0) }
    }

    /// The size most of the text has: headings are what stands above it.
    private static func bodySize(_ text: NSAttributedString) -> CGFloat {
        var weight: [CGFloat: Int] = [:]
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if let font = value as? RichFont { weight[font.pointSize, default: 0] += range.length }
        }
        return weight.max { $0.value < $1.value }?.key ?? 17
    }

    private static func allCode(_ text: NSAttributedString) -> Bool {
        var code = true, any = false
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, stop in
            guard (text.string as NSString).substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).count > 0 else { return }
            any = true
            if !((value as? RichFont).map(isMono) ?? false) { code = false; stop.pointee = true }
        }
        return any && code
    }

    private static func isMono(_ font: RichFont) -> Bool {
        trait(font, mono) || font.fontName.lowercased().contains("mono") || font.fontName.lowercased().contains("courier") || font.fontName.lowercased().contains("menlo")
    }

    /// A font's bold, italic and monospace traits, named per platform.
    #if KORE_MAC
    private typealias Traits = NSFontDescriptor.SymbolicTraits
    private static let bold = Traits.bold, italic = Traits.italic, mono = Traits.monoSpace
    #else
    private typealias Traits = UIFontDescriptor.SymbolicTraits
    private static let bold = Traits.traitBold, italic = Traits.traitItalic, mono = Traits.traitMonoSpace
    #endif

    private static func trait(_ font: RichFont?, _ trait: Traits) -> Bool {
        font?.fontDescriptor.symbolicTraits.contains(trait) ?? false
    }

    /// A paragraph set larger than the body is a heading: much larger `#`,
    /// larger `##`, the body size in bold on a short line `###`.
    private static func headingLevel(_ text: NSAttributedString, _ range: NSRange, body: CGFloat) -> Int {
        guard range.length > 0, range.length < 200 else { return 0 }
        var size: CGFloat = 0, bold = true
        text.enumerateAttribute(.font, in: range) { value, run, _ in
            guard let font = value as? RichFont else { bold = false; return }
            if (text.string as NSString).substring(with: run).trimmingCharacters(in: .whitespaces).isEmpty { return }
            size = max(size, font.pointSize)
            if !trait(font, Self.bold) { bold = false }
        }
        if size >= body * 1.6 { return 1 }
        if size >= body * 1.3 { return 2 }
        if size >= body * 1.1 && bold { return 3 }
        return 0
    }

    /// One paragraph's runs as Markdown; `plain` drops bold (a heading's own).
    private static func inlineMarkdown(_ text: NSAttributedString, _ range: NSRange, plain: Bool) -> String {
        var out = ""
        text.enumerateAttributes(in: range) { attrs, run, _ in
            var words = (text.string as NSString).substring(with: run)
                .replacingOccurrences(of: "\u{FFFC}", with: "")
                .replacingOccurrences(of: "\u{2028}", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
            guard !words.isEmpty else { return }
            let core = words.trimmingCharacters(in: .whitespaces)
            guard !core.isEmpty else { out += words; return }
            let lead = String(words.prefix { $0 == " " }), trail = String(words.reversed().prefix { $0 == " " })
            words = core
            let font = attrs[.font] as? RichFont
            if let font, isMono(font) {
                words = "`" + words + "`"
            } else {
                if trait(font, italic) { words = "*" + words + "*" }
                if trait(font, Self.bold), !plain { words = "**" + words + "**" }
            }
            if let strike = attrs[.strikethroughStyle] as? Int, strike != 0 { words = "~~" + words + "~~" }
            let link = (attrs[.link] as? URL)?.absoluteString ?? attrs[.link] as? String
            if let link, link.hasPrefix("http") || link.hasPrefix("mailto:") {
                words = link == core ? link : "[\(words)](\(link))"
            }
            out += lead + words + trail
        }
        // Neighbouring runs with the same mark join (`**a** **b**` stays, `**a****b**` merges).
        for mark in ["**", "~~", "`"] { out = out.replacingOccurrences(of: mark + mark, with: "") }
        return out
    }

    // MARK: Out

    /// Puts a note's passage on the pasteboard three ways.
    @MainActor
    static func copy(_ markdown: String) {
        #if KORE_MAC
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(markdown, forType: NSPasteboard.PasteboardType(markdownType))
        board.setString(html(markdown), forType: .html)
        board.setString(plain(markdown), forType: .string)
        #else
        UIPasteboard.general.setItems([[
            markdownType: markdown,
            UTType.html.identifier: html(markdown),
            UTType.utf8PlainText.identifier: plain(markdown),
        ]])
        #endif
    }

    /// The passage as clean text: list dots and checkboxes as characters,
    /// marks and link syntax gone, a web link as its words and address.
    static func plain(_ markdown: String) -> String {
        lines(markdown).map { line in
            let indent = String(repeating: "  ", count: line.depth)
            switch line.kind {
            case .heading: return inline(line.text, html: false)
            case .bullet: return indent + "• " + inline(line.text, html: false)
            case .number(let n): return indent + "\(n). " + inline(line.text, html: false)
            case .task(let done): return indent + (done ? "☑ " : "☐ ") + inline(line.text, html: false)
            case .quote: return "“" + inline(line.text, html: false) + "”"
            case .code: return line.text
            case .text: return inline(line.text, html: false)
            }
        }
        .joined(separator: "\n")
    }

    /// The passage as HTML for apps that paste rich text.
    static func html(_ markdown: String) -> String {
        var out = "<meta charset=\"utf-8\">"
        var open: [String] = []
        func close(to depth: Int) { while open.count > depth { out += "</\(open.removeLast())>" } }
        var code = false
        for line in lines(markdown) {
            if case .code = line.kind {
                close(to: 0)
                if !code { out += "<pre>"; code = true } else { out += "\n" }
                out += escape(line.text)
                continue
            } else if code { out += "</pre>"; code = false }
            let tag: String?
            switch line.kind {
            case .bullet, .task: tag = "ul"
            case .number: tag = "ol"
            default: tag = nil
            }
            if let tag {
                close(to: line.depth + 1)
                while open.count < line.depth + 1 { out += "<\(tag)>"; open.append(tag) }
                if open.last != tag { close(to: line.depth); out += "<\(tag)>"; open.append(tag) }
                let box: String
                if case .task(let done) = line.kind { box = done ? "☑ " : "☐ " } else { box = "" }
                out += "<li>" + box + inline(line.text, html: true) + "</li>"
                continue
            }
            close(to: 0)
            switch line.kind {
            case .heading(let level): out += "<h\(level)>" + inline(line.text, html: true) + "</h\(level)>"
            case .quote: out += "<blockquote>" + inline(line.text, html: true) + "</blockquote>"
            default: out += line.text.isEmpty ? "" : "<p>" + inline(line.text, html: true) + "</p>"
            }
        }
        if code { out += "</pre>" }
        close(to: 0)
        return out
    }

    private enum Kind { case heading(Int), bullet, number(Int), task(Bool), quote, code, text }
    private struct Line { let kind: Kind; let depth: Int; let text: String }

    private static func lines(_ markdown: String) -> [Line] {
        var out: [Line] = []
        var fenced = false
        for raw in markdown.components(separatedBy: "\n") {
            if raw.trimmingCharacters(in: .whitespaces).hasPrefix("```") { fenced.toggle(); continue }
            if fenced { out.append(Line(kind: .code, depth: 0, text: raw)); continue }
            let indent = raw.prefix { $0 == "\t" || $0 == " " }
            let depth = indent.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) } / 4
            let line = String(raw.dropFirst(indent.count))
            if let m = line.firstMatch(of: #/^(#{1,6}) (.*)$/#) {
                out.append(Line(kind: .heading(m.1.count), depth: 0, text: String(m.2)))
            } else if let m = line.firstMatch(of: #/^[-*+] \[([ xX])\] (.*)$/#) {
                out.append(Line(kind: .task(m.1 != " "), depth: depth, text: String(m.2)))
            } else if let m = line.firstMatch(of: #/^[-*+] (.*)$/#) {
                out.append(Line(kind: .bullet, depth: depth, text: String(m.1)))
            } else if let m = line.firstMatch(of: #/^(\d+)[.)] (.*)$/#) {
                out.append(Line(kind: .number(Int(m.1) ?? 1), depth: depth, text: String(m.2)))
            } else if let m = line.firstMatch(of: #/^> ?(.*)$/#) {
                out.append(Line(kind: .quote, depth: 0, text: String(m.1)))
            } else if !(line.isEmpty && out.last.map({ if case .text = $0.kind { $0.text.isEmpty } else { false } }) == true) {
                out.append(Line(kind: .text, depth: 0, text: line))
            }
        }
        while let last = out.last, case .text = last.kind, last.text.isEmpty { out.removeLast() }
        return out
    }

    /// Inline marks as HTML tags, or dropped for clean text.
    private static func inline(_ text: String, html: Bool) -> String {
        var s = html ? escape(text) : text
        // Links first, so their words get the other marks.
        s = s.replacing(#/!\[[^\]]*\]\([^)]*\)/#) { _ in "" }
        s = s.replacing(#/\[\[([^\]|]+)\|([^\]]+)\]\]/#) { String($0.2) }
        s = s.replacing(#/\[\[([^\]]+)\]\]/#) { String($0.1) }
        s = s.replacing(#/\[([^\]]+)\]\(([^)\s]+)\)/#) { m in
            html ? "<a href=\"\(m.2)\">\(m.1)</a>" : (m.1 == m.2 ? String(m.2) : "\(m.1) (\(m.2))")
        }
        let marks: [(Regex<(Substring, Substring)>, String)] = [
            (#/\*\*([^*]+)\*\*/#, "b"), (#/__([^_]+)__/#, "b"), (#/\*([^*]+)\*/#, "i"), (#/\b_([^_]+)_\b/#, "i"),
            (#/~~([^~]+)~~/#, "s"), (#/==([^=]+)==/#, "mark"), (#/`([^`]+)`/#, "code"),
        ]
        for (pattern, tag) in marks {
            s = s.replacing(pattern) { html ? "<\(tag)>\($0.1)</\(tag)>" : String($0.1) }
        }
        // Block ids and comments stay in the note.
        s = s.replacing(#/\s\^[A-Za-z0-9-]+$/#) { _ in "" }
        s = s.replacing(#/%%.*?%%/#) { _ in "" }
        return s
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}

#if KORE_MAC
extension NSPasteboard {
    /// The item's data for a type identifier, as `UIPasteboard` reads it.
    func data(_ type: String) -> Data? { data(forType: NSPasteboard.PasteboardType(type)) }
}
#else
extension UIPasteboard {
    func data(_ type: String) -> Data? { data(forPasteboardType: type) }
}
#endif
