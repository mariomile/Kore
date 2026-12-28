import UIKit

/// What the editor needs from outside the text to draw its embeds: the
/// words of an embedded note, which frames the reader has chosen to show, and
/// how tall a live card turned out. The editor fills these in.
final class EmbedServices {
    var note: (EmbedSyntax.NoteEmbed) -> EmbedBlock.NoteContent = { _ in EmbedBlock.NoteContent(title: "", message: "Loading note…") }
    var isShown: (String) -> Bool = { _ in false }
    var height: (String) -> CGFloat? = { _ in nil }
}

/// What a live card loads: a diagram's or a formula's source, a snippet of HTML, or a page.
struct WebSpec: Equatable {
    enum Source: Equatable { case media(URL, video: Bool, title: String), mermaid(String), math(String), html(String), page(EmbedSyntax.Iframe), collection(CollectionFence), base(String, view: String?) }
    let key: String
    let source: Source
    let height: CGFloat
}

/// A card laid out at one width, drawn above its paragraph in the room the
/// paragraph's style keeps there (as `LinkCard`): an embedded note, a file, a
/// sub page, a frame waiting for its Show, or a live web card (a diagram,
/// HTML, a page), which draws only its backdrop: `WebEmbeds` puts the web
/// view over it.
final class EmbedBlock: NSObject {
    /// An embedded note's words, as `EmbeddedNote` shows them.
    struct NoteContent {
        var title: String
        /// The note's Markdown (the whole note, or the section a heading or block names).
        var markdown: String? = nil
        var message: String? = nil
        /// The note's path, nil when no note is found.
        var path: String? = nil
    }

    enum Kind {
        case note(NoteContent, target: String, heading: String?)
        case file(String)
        /// A PDF: its title, the file as written, and whether the first page shows above the name.
        case pdf(title: String, file: String, stage: Bool)
        case page(title: String, preview: String)
        /// A row standing in for remote content and what a tap on it does: a
        /// Show pill shows it, a link whose preview has not come opens; a
        /// lock (nil) does nothing.
        case placeholder(icon: String, title: String, caption: String, tap: Tap?)
        case web(WebSpec)
    }

    /// What a tap on the card does.
    enum Tap: Equatable {
        case note(target: String, heading: String?)
        case file(String)
        case page
        case show(String)
        /// Opens a page in the browser.
        case web(String)

        var isShow: Bool { if case .show = self { true } else { false } }
    }

    let kind: Kind
    let size: CGSize
    private let body: NSAttributedString?
    /// What a live card shows until its page is ready.
    private let waiting: EmbedBlock?

    private static let pad = Tokens.space3
    /// The body of an embedded note shows this much, then fades out.
    private static let maxBody: CGFloat = 240
    private static let header: CGFloat = 24
    /// A PDF card: the first page's stage over the name row.
    private static let pdfStage: CGFloat = 200
    private static let pdfFooter: CGFloat = 60

    init(_ kind: Kind, width: CGFloat, waiting: EmbedBlock? = nil) {
        self.kind = kind
        self.waiting = waiting
        let inner = width - Self.pad * 2
        var height = Self.pad * 2
        var body: NSAttributedString?
        switch kind {
        case .note(let content, _, _):
            height += Self.header
            if let markdown = content.markdown, !markdown.isEmpty {
                let text = Self.excerpt(markdown)
                body = text
                height += Tokens.space2 + min(Self.maxBody, Self.measure(text, inner))
            } else {
                height += Tokens.space2 + Self.measure(Self.message(content.message ?? "This note is empty."), inner)
            }
        case .file:
            height += 28
        case .pdf(_, _, let stage):
            height = Self.pdfFooter + (stage ? Self.pdfStage : 0)
        case .page(_, let preview):
            height += 24 + (preview.isEmpty ? 0 : Tokens.space1 + min(Self.measure(Self.previewText(preview), inner - 28), 2 * 20))
        case .placeholder(_, _, let caption, let tap):
            let pill: CGFloat = tap?.isShow == true ? 72 + Tokens.space3 : 0
            height = max(68, Self.pad * 2 + 18 + Tokens.space1 + Self.measure(Self.caption(caption), inner - 44 - pill - Tokens.space3))
        case .web(let spec):
            height = spec.height
        }
        self.body = body
        size = CGSize(width: width, height: ceil(height))
    }

    var web: WebSpec? {
        if case .web(let spec) = kind { return spec }
        return nil
    }

    var tap: Tap? {
        switch kind {
        case .note(_, let target, let heading): .note(target: target, heading: heading)
        case .file(let name): .file(name)
        case .pdf(_, let file, _): .file((file as NSString).lastPathComponent)
        case .page: .page
        case .placeholder(_, _, _, let tap): tap
        case .web: nil
        }
    }

    /// What VoiceOver says of a card a tap acts on, nil for the rest.
    var spoken: (label: String, value: String)? {
        guard let tap else { return nil }
        return switch kind {
        case .note(let content, _, _): (content.title, content.message ?? "Embedded note")
        case .file(let name): (name, "File")
        case .pdf(let title, _, _): (title, "PDF")
        case .page(let title, let preview): (title.isEmpty ? "Untitled page" : title, preview)
        case .placeholder(_, let title, let caption, _): (tap.isShow ? "Show \(title)" : title, caption)
        case .web: nil
        }
    }

    // MARK: Text

    private static func measure(_ s: NSAttributedString, _ width: CGFloat) -> CGFloat {
        ceil(s.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil).height)
    }

    private static func message(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: Tokens.inter(14), .foregroundColor: Tokens.textMuted])
    }

    private static func caption(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: Tokens.inter(13), .foregroundColor: Tokens.textMuted])
    }

    private static func previewText(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: Tokens.inter(14), .foregroundColor: Tokens.textSecondary])
    }

    /// An embedded note's Markdown as quiet reading text: headings semibold,
    /// lists with their dots and boxes, quotes italic, pictures and syntax gone.
    static func excerpt(_ markdown: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var fenced = false
        let lines = NoteMarks.reading(markdown).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        for raw in lines {
            if raw.hasPrefix("```") { fenced.toggle(); continue }
            var line = raw
            var attributes: [NSAttributedString.Key: Any] = [.font: Tokens.inter(15), .foregroundColor: Tokens.text]
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineHeightMultiple = 1.1
            paragraph.paragraphSpacing = 3
            if fenced {
                attributes[.font] = Tokens.mono(13)
                attributes[.foregroundColor] = Tokens.textSecondary
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                continue
            } else if let m = line.range(of: #"^#{1,6} "#, options: .regularExpression) {
                let level = line[m].count - 1
                line = String(line[m.upperBound...])
                attributes[.font] = Tokens.inter(level == 1 ? 18 : 16, .semibold)
                paragraph.paragraphSpacingBefore = 4
            } else if let m = line.range(of: #"^(\s*)[-*+] \#(TaskMarks.box) "#, options: .regularExpression) {
                let state = NoteMarks.TaskState(marker: line[m]) ?? .todo
                line = state.sign + "  " + String(line[m.upperBound...])
                if state.isClosed { attributes[.foregroundColor] = Tokens.textMuted }
            } else if let m = line.range(of: #"^\s*[-*+] "#, options: .regularExpression) {
                line = "•  " + String(line[m.upperBound...])
            } else if let m = line.range(of: #"^>\s?(\[![A-Za-z-]+\][+-]?\s?)?"#, options: .regularExpression) {
                line = String(line[m.upperBound...])
                attributes[.font] = Tokens.interItalic(15)
                attributes[.foregroundColor] = Tokens.textSecondary
            } else if line.hasPrefix("|") {
                line = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.range(of: #"^:?-+:?$"#, options: .regularExpression) == nil }.joined(separator: "  ·  ")
                if line.isEmpty { continue }
            }
            if !fenced {
                line = line.replacingOccurrences(of: #"!\[[^\]]*\]\([^)]*\)|!\[\[[^\]]*\]\]"#, with: "", options: .regularExpression)
                line = EmbedSyntax.plain(line)
                if line.isEmpty { continue }
            }
            attributes[.paragraphStyle] = paragraph
            if out.length > 0 { out.append(NSAttributedString(string: "\n")) }
            out.append(NSAttributedString(string: line, attributes: attributes))
        }
        return out
    }

    // MARK: Drawing

    /// Draws the card with its top-left at `origin`.
    func draw(at origin: CGPoint, images: EditorImages? = nil, traits: UITraitCollection) {
        if let waiting { return waiting.draw(at: origin, images: images, traits: traits) }
        let rect = CGRect(origin: origin, size: size)
        Tokens.surfaceHover.resolvedColor(with: traits).setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: Tokens.radiusXl).fill()
        let inner = rect.insetBy(dx: Self.pad, dy: Self.pad)
        func text(_ s: NSAttributedString, at y: CGFloat, x: CGFloat = inner.minX, width: CGFloat? = nil, maxHeight: CGFloat? = nil) -> CGFloat {
            let w = width ?? (inner.maxX - x)
            let h = min(Self.measure(s, w), maxHeight ?? .greatestFiniteMagnitude)
            s.draw(with: CGRect(x: x, y: y, width: w, height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            return y + h
        }
        func icon(_ name: String, at frame: CGRect, color: UIColor) {
            UIImage.kore(name, size: frame.width)?.withTintColor(color.resolvedColor(with: traits), renderingMode: .alwaysOriginal).draw(in: frame)
        }
        switch kind {
        case .note(let content, _, _):
            icon("Note", at: CGRect(x: inner.minX, y: inner.minY + 3, width: 18, height: 18), color: Tokens.textSecondary)
            let title = NSAttributedString(string: content.title, attributes: [.font: Tokens.inter(15, .semibold), .foregroundColor: Tokens.text])
            _ = text(title, at: inner.minY + 2, x: inner.minX + 18 + Tokens.space2, width: inner.width - 18 - 16 - Tokens.space2 * 2, maxHeight: 20)
            if content.path != nil { icon("ExternalLink", at: CGRect(x: inner.maxX - 16, y: inner.minY + 4, width: 16, height: 16), color: Tokens.textMuted) }
            let top = inner.minY + Self.header + Tokens.space2
            if let body {
                let height = min(Self.maxBody, Self.measure(body, inner.width))
                let clip = CGRect(x: inner.minX, y: top, width: inner.width, height: height)
                UIGraphicsGetCurrentContext()?.saveGState()
                UIBezierPath(rect: clip).addClip()
                body.draw(with: CGRect(x: clip.minX, y: clip.minY, width: clip.width, height: Self.measure(body, inner.width)), options: [.usesLineFragmentOrigin], context: nil)
                UIGraphicsGetCurrentContext()?.restoreGState()
                if Self.measure(body, inner.width) > Self.maxBody { fade(over: CGRect(x: rect.minX, y: clip.maxY - 36, width: rect.width, height: 36), traits: traits) }
            } else {
                _ = text(Self.message(content.message ?? "This note is empty."), at: top)
            }
        case .file(let name):
            icon("Paperclip", at: CGRect(x: inner.minX, y: inner.minY + 4, width: 20, height: 20), color: Tokens.textSecondary)
            _ = text(NSAttributedString(string: name, attributes: [.font: Tokens.inter(15, .medium), .foregroundColor: Tokens.text]),
                     at: inner.minY + 4, x: inner.minX + 20 + Tokens.space2, width: inner.width - 20 - 16 - Tokens.space2 * 2, maxHeight: 20)
            icon("ExternalLink", at: CGRect(x: inner.maxX - 16, y: inner.minY + 6, width: 16, height: 16), color: Tokens.textMuted)
        case .pdf(let title, let file, let stage):
            let footer = CGRect(x: rect.minX, y: rect.maxY - Self.pdfFooter, width: rect.width, height: Self.pdfFooter)
            if stage {
                // The first page as a sheet peeking out of the card, cropped by the name row.
                let sheetWidth = min(rect.width * 0.62, 272)
                if let page = images?.pdfPage(file, width: sheetWidth), page.size.width > 0 {
                    let sheet = CGRect(x: rect.midX - sheetWidth / 2, y: rect.minY + 20, width: sheetWidth, height: sheetWidth * page.size.height / page.size.width)
                    let context = UIGraphicsGetCurrentContext()
                    context?.saveGState()
                    UIBezierPath(rect: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: footer.minY - rect.minY)).addClip()
                    UIColor.white.setFill()
                    let corners = UIBezierPath(roundedRect: sheet, byRoundingCorners: [.topLeft, .topRight], cornerRadii: CGSize(width: Tokens.radiusMd, height: Tokens.radiusMd))
                    corners.fill()
                    corners.addClip()
                    page.draw(in: sheet)
                    context?.restoreGState()
                }
            }
            let badge = CGRect(x: footer.minX + Self.pad, y: footer.midY - 18, width: 36, height: 36)
            Tokens.surface.resolvedColor(with: traits).setFill()
            UIBezierPath(roundedRect: badge, cornerRadius: Tokens.radiusMd).fill()
            icon("Note", at: CGRect(x: badge.midX - 10, y: badge.midY - 10, width: 20, height: 20), color: Tokens.textSecondary)
            let textX = badge.maxX + Tokens.space3
            let textWidth = footer.maxX - Self.pad - 16 - Tokens.space3 - textX
            let y = text(NSAttributedString(string: title, attributes: [.font: Tokens.inter(15, .semibold), .foregroundColor: Tokens.text]), at: footer.midY - 18, x: textX, width: textWidth, maxHeight: 20)
            _ = text(NSAttributedString(string: "PDF", attributes: [.font: Tokens.inter(12), .foregroundColor: Tokens.textMuted]), at: y, x: textX, width: textWidth, maxHeight: 16)
            icon("ExternalLink", at: CGRect(x: footer.maxX - Self.pad - 16, y: footer.midY - 8, width: 16, height: 16), color: Tokens.textMuted)
        case .page(let title, let preview):
            icon("Note", at: CGRect(x: inner.minX, y: inner.minY + 2, width: 20, height: 20), color: Tokens.accent)
            let head = NSAttributedString(string: title.isEmpty ? "Untitled page" : title, attributes: [.font: Tokens.inter(16, .semibold), .foregroundColor: Tokens.text])
            _ = text(head, at: inner.minY + 1, x: inner.minX + 20 + Tokens.space2, width: inner.width - 20 - 16 - Tokens.space2 * 2, maxHeight: 22)
            icon("ChevronRight", at: CGRect(x: inner.maxX - 16, y: inner.minY + 4, width: 16, height: 16), color: Tokens.textMuted)
            if !preview.isEmpty { _ = text(Self.previewText(preview), at: inner.minY + 24 + Tokens.space1, x: inner.minX, width: inner.width - 28, maxHeight: 40) }
        case .placeholder(let name, let title, let caption, let tap):
            let tile = CGRect(x: inner.minX, y: rect.midY - 22, width: 44, height: 44)
            Tokens.surfaceActive.resolvedColor(with: traits).setFill()
            UIBezierPath(roundedRect: tile, cornerRadius: Tokens.radiusLg).fill()
            icon(name, at: CGRect(x: tile.midX - 11, y: tile.midY - 11, width: 22, height: 22), color: Tokens.textSecondary)
            let textX = tile.maxX + Tokens.space3
            let textWidth = inner.maxX - (tap?.isShow == true ? 72 + Tokens.space3 : 0) - textX
            let y = text(NSAttributedString(string: title, attributes: [.font: Tokens.inter(15, .semibold), .foregroundColor: Tokens.text]), at: inner.minY + 2, x: textX, width: textWidth, maxHeight: 20)
            _ = text(Self.caption(caption), at: y + Tokens.space1, x: textX, width: textWidth)
            guard tap?.isShow == true else { break }
            // The Show pill: the accent's soft tone, as the date chips.
            let pill = CGRect(x: inner.maxX - 64, y: rect.midY - 16, width: 64, height: 32)
            Tokens.accentSoft.resolvedColor(with: traits).setFill()
            UIBezierPath(roundedRect: pill, cornerRadius: 16).fill()
            let label = NSAttributedString(string: "Show", attributes: [.font: Tokens.inter(14, .semibold), .foregroundColor: Tokens.accentSoftText])
            let s = label.size()
            label.draw(at: CGPoint(x: pill.midX - s.width / 2, y: pill.midY - s.height / 2))
        case .web:
            break
        }
    }

    /// The surface step fading into the card's bottom edge, where a long note is cut.
    private func fade(over rect: CGRect, traits: UITraitCollection) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let base = Tokens.surfaceHover.resolvedColor(with: traits)
        let colors = [base.withAlphaComponent(0).cgColor, base.cgColor] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { return }
        context.saveGState()
        UIBezierPath(rect: rect).addClip()
        context.drawLinearGradient(gradient, start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY), options: [])
        context.restoreGState()
    }
}
