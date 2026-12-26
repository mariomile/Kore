#if KORE_MAC
import AppKit
private typealias RichFont = NSFont
typealias RichBoard = NSPasteboard
#else
import UIKit
private typealias RichFont = UIFont
typealias RichBoard = UIPasteboard
#endif
import ImageIO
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
    static func copy(_ markdown: String, to board: RichBoard = .general) {
        #if KORE_MAC
        board.clearContents()
        board.setString(markdown, forType: NSPasteboard.PasteboardType(markdownType))
        board.setString(html(markdown), forType: .html)
        board.setString(plain(markdown), forType: .string)
        #else
        board.setItems([[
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
            case .code, .rule, .table: return line.text
            case .text: return inline(line.text, html: false)
            }
        }
        .joined(separator: "\n")
    }

    /// The passage as HTML for apps that paste rich text.
    static func html(_ markdown: String) -> String {
        "<meta charset=\"utf-8\">" + blocks(lines(markdown)) { inline($0, html: true) }
    }

    /// Lines as HTML blocks, each line's text through `words`.
    private static func blocks(_ lines: [Line], words: (String) -> String) -> String {
        var out = ""
        var open: [String] = []
        func close(to depth: Int) { while open.count > depth { out += "</\(open.removeLast())>" } }
        var code = false
        for line in lines {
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
                out += "<li>" + box + words(line.text) + "</li>"
                continue
            }
            close(to: 0)
            switch line.kind {
            case .heading(let level): out += "<h\(level)>" + words(line.text) + "</h\(level)>"
            case .quote: out += "<blockquote>" + words(line.text) + "</blockquote>"
            case .rule: out += "<hr>"
            case .table(let rows):
                out += "<table>"
                for (index, row) in rows.enumerated() {
                    let tag = index == 0 ? "th" : "td"
                    out += "<tr>" + row.map { "<\(tag)>" + words($0) + "</\(tag)>" }.joined() + "</tr>"
                }
                out += "</table>"
            default: out += line.text.isEmpty ? "" : "<p>" + words(line.text) + "</p>"
            }
        }
        if code { out += "</pre>" }
        close(to: 0)
        return out
    }

    // MARK: Page

    /// A note's body as one HTML page that stands alone (Tauri's
    /// note-export.tsx): the title on top unless the body opens with its own
    /// `#` line, the app's colours, and a button that prints or saves a PDF.
    /// `image` answers an embed's source with what `<img>` loads (a `data:`
    /// URI, a web address), nil when there is no such picture.
    static func page(_ markdown: String, title: String, palette: KoreTokensGen.Palette, image: (String) -> String?) -> String {
        let first = markdown.components(separatedBy: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let heading = first?.trimmingCharacters(in: .whitespaces).hasPrefix("# ") == true ? "" : "<h1>\(escape(title))</h1>"
        let body = blocks(pageLines(markdown)) { pageInline($0, image: image) }
        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(title))</title>
        <style>
        \(pageCSS(palette))
        </style>
        </head>
        <body>
        <main>
        \(heading)\(body)
        </main>
        <button type="button" onclick="window.print()">Print / Save as PDF</button>
        </body>
        </html>

        """
    }

    /// The page of a note kept in `folder`, the vault's pictures inside it; a
    /// picture on the web stays a link to it, as on any page.
    static func page(_ markdown: String, title: String, palette: KoreTokensGen.Palette, vault: Vault, folder: String) -> String {
        page(markdown, title: title, palette: palette) { source in
            ImageEmbed.isWeb(source) ? source : vault.attachmentURL(source, beside: folder).flatMap(dataURI)
        }
    }

    /// A picture to carry inside a page: upright, at most 2048 px a side, a
    /// JPEG, or a PNG when it has transparency. Drawings (SVG) go as they
    /// are. Nil when the file is no picture.
    static func dataURI(_ url: URL) -> String? {
        autoreleasepool {
            if UTType(filenameExtension: url.pathExtension) == .svg {
                return (try? Data(contentsOf: url)).map { "data:image/svg+xml;base64," + $0.base64EncodedString() }
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048,
            ]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let kind: UTType = properties?[kCGImagePropertyHasAlpha] as? Bool == true ? .png : .jpeg
            let out = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(out, kind.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return nil }
            return "data:\(kind == .png ? "image/png" : "image/jpeg");base64," + (out as Data).base64EncodedString()
        }
    }

    /// The exported file's name: the title, what a path can't hold as dashes.
    static func pageFileName(_ title: String) -> String {
        let safe = title.replacingOccurrences(of: #"[\\/:]"#, with: "-", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return (safe.isEmpty ? "note" : safe) + ".html"
    }

    /// The lines a page draws: tables and rules as such, a callout's
    /// `[!kind]` as its title.
    private static func pageLines(_ markdown: String) -> [Line] {
        let all = lines(markdown)
        func text(_ index: Int) -> String? {
            guard index < all.count, case .text = all[index].kind else { return nil }
            return all[index].text
        }
        func cells(_ row: String) -> [String] {
            let ns = row as NSString
            return EditorSyntax.tableCells(row).cells.map {
                ns.substring(with: $0).replacingOccurrences(of: "\\|", with: "|").trimmingCharacters(in: .whitespaces)
            }
        }
        var out: [Line] = []
        var index = 0
        while index < all.count {
            let line = all[index]
            index += 1
            if let row = text(index - 1), row.hasPrefix("|"), let rule = text(index),
               rule.range(of: #"^\|\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$"#, options: .regularExpression) != nil {
                var rows = [cells(row)]
                index += 1
                while let next = text(index), next.hasPrefix("|") {
                    rows.append(cells(next))
                    index += 1
                }
                out.append(Line(kind: .table(rows), depth: 0, text: ""))
            } else if let words = text(index - 1), words.range(of: #"^(-{3,}|\*{3,}|_{3,})\s*$"#, options: .regularExpression) != nil {
                out.append(Line(kind: .rule, depth: 0, text: ""))
            } else if case .quote = line.kind, let callout = line.text.firstMatch(of: #/^\[!([^\]]+)\][+-]?\s*(.*)$/#) {
                let title = callout.2.isEmpty ? String(callout.1).capitalized : String(callout.2)
                out.append(Line(kind: .quote, depth: 0, text: "**" + title + "**"))
            } else {
                out.append(line)
            }
        }
        return out
    }

    /// A line's inline marks, its pictures in place. The pictures wait aside
    /// while the marks are read, so nothing in them is taken for a mark; one
    /// that is missing leaves its words.
    private static func pageInline(_ text: String, image: (String) -> String?) -> String {
        var pictures: [String] = []
        // The character that holds a picture's place never comes from the note.
        let held = text.replacingOccurrences(of: "\u{FFFC}", with: "").replacing(#/!\[\[([^\]|]+)(?:\|([^\]]*))?\]\]|!\[([^\]]*)\]\(<?([^)>]+?)>?(?:\s+"[^"]*")?\)/#) { match -> String in
            let source = String(match.1 ?? match.4 ?? "")
            let label = String(match.2 ?? match.3 ?? "")
            guard let address = image(source) else { return match.1 == nil ? label : source }
            // `|300` (or `|300x200`) after the words is the width it shows at.
            var words = label.components(separatedBy: "|")
            var width = ""
            if let size = words.last?.firstMatch(of: #/^\s*(\d+)(?:x\d+)?\s*$/#) {
                width = " width=\"\(size.1)\""
                words.removeLast()
            }
            // Base64 has nothing to escape, and a picture is megabytes of it.
            let src = address.hasPrefix("data:") ? address : escape(address)
            pictures.append("<img src=\"\(src)\" alt=\"\(escape(words.joined(separator: " ")))\"\(width)>")
            return "\u{FFFC}\(pictures.count - 1)\u{FFFC}"
        }
        var out = inline(held, html: true)
        for (index, picture) in pictures.enumerated() {
            out = out.replacingOccurrences(of: "\u{FFFC}\(index)\u{FFFC}", with: picture)
        }
        return out
    }

    private static func pageCSS(_ palette: KoreTokensGen.Palette) -> String {
        func ink(_ c: KoreRGBA) -> String {
            let parts = [c.red, c.green, c.blue].map { String(Int(($0 * 255).rounded())) }
            return "rgba(" + parts.joined(separator: ", ") + ", \(c.alpha))"
        }
        return """
        body { margin: 0; background: \(ink(palette.surfaceApp)); color: \(ink(palette.text)); font: 16px/1.6 Inter, -apple-system, system-ui, sans-serif; -webkit-font-smoothing: antialiased; }
        main { box-sizing: border-box; max-width: 46rem; min-height: 100vh; margin: 0 auto; padding: 3.5rem 2rem 6rem; background: \(ink(palette.surface)); overflow-wrap: break-word; }
        h1, h2, h3, h4, h5, h6 { line-height: 1.3; }
        a { color: \(ink(palette.accent)); }
        img { max-width: 100%; border-radius: 12px; }
        pre, code { font-family: ui-monospace, monospace; font-size: 0.9em; background: \(ink(palette.surfaceHover)); border-radius: 6px; }
        pre { padding: 1rem; border-radius: 12px; white-space: pre-wrap; }
        code { padding: 0.1em 0.3em; }
        mark { background: \(ink(palette.accentSoft)); color: inherit; border-radius: 4px; }
        blockquote { margin: 0; padding: 0.2rem 1rem; border-left: 3px solid \(ink(palette.border)); color: \(ink(palette.textSecondary)); }
        table { border-collapse: collapse; }
        th, td { padding: 0.4rem 0.8rem; border: 1px solid \(ink(palette.border)); text-align: start; }
        hr { border: none; border-top: 1px solid \(ink(palette.rule)); margin: 2rem 0; }
        button { position: fixed; right: 1.25rem; bottom: 1.25rem; padding: 0.5rem 0.9rem; border: none; border-radius: 999px; background: \(ink(palette.accentFill)); color: \(ink(palette.textOnBrand)); font: inherit; font-size: 0.85rem; cursor: pointer; }
        @media print { body, main { background: none; } body, a, blockquote, mark { color: black; } main { max-width: none; min-height: 0; padding: 0; } button { display: none; } }
        """
    }

    private enum Kind { case heading(Int), bullet, number(Int), task(Bool), quote, code, text, rule, table([[String]]) }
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
            } else if let m = line.firstMatch(of: #/^[-*+] \[([ xX\/>-])\] (.*)$/#) {
                out.append(Line(kind: .task(TaskMarks.isClosed(String(m.1))), depth: depth, text: String(m.2)))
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
        s = s.replacing(#/\[([^\]]+)\]\(([^)\s]+)\)/#) { m -> String in
            guard html else { return m.1 == m.2 ? String(m.2) : "\(m.1) (\(m.2))" }
            // A picture's place inside an address would put its tag in the link's own.
            return opens(String(m.2)) && !m.2.contains("\u{FFFC}") ? "<a href=\"\(m.2)\">\(m.1)</a>" : String(m.1)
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

    /// The addresses a page may link to. Anything else a note holds
    /// (`javascript:`, `data:`, a path in the vault) leaves only its words.
    private static func opens(_ address: String) -> Bool {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["http:", "https:", "mailto:", "#"].contains { address.hasPrefix($0) }
    }

    /// Quotes too: a link's address sits inside an attribute.
    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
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
