import UIKit

/// A link card laid out at one width: the room it takes above its line and
/// how it draws there. A card (`.card`) is one row: the thumbnail on the
/// left, the title and the site beside it. `compact` is one line. A preview
/// (`.large`) is the real thing: a page's picture across the top, the whole
/// X post, the video with its saved moments under it.
final class LinkCard: NSObject {
    let url: String
    let preview: LinkPreview
    let size: CGSize
    let indent: CGFloat
    let layout: EmbedSyntax.Layout
    /// A video preview's saved moments (`- [7:05](https://youtu.be/ID?t=425) words`).
    let moments: [(seconds: Int, label: String)]

    private static let pad = Tokens.space3
    private static let thumb: CGFloat = 64
    private static let face: CGFloat = 36
    static let chipHeight: CGFloat = 32

    init(url: String, preview: LinkPreview, width: CGFloat, indent: CGFloat, layout: EmbedSyntax.Layout = .card, moments: [(seconds: Int, label: String)] = []) {
        self.url = url
        self.preview = preview
        self.indent = indent
        self.layout = layout
        self.moments = preview.kind == .video && layout == .large ? moments : []
        let inner = width - Self.pad * 2
        var height = Self.pad * 2
        switch (preview.kind, layout) {
        case (_, .compact):
            height += 20
        case (.page, .large) where preview.imageURL != nil:
            let text = inner
            height += inner * 9 / 16 + Tokens.space2 + Self.measure(Self.title(preview), text) + Tokens.space1 + Self.measure(Self.site(preview), text)
            if let d = Self.description(preview) { height += Tokens.space1 + Self.measure(d, text) }
        case (.post, .large):
            height += Self.face
            if let d = Self.description(preview) { height += Tokens.space2 + Self.measure(d, inner) }
            if preview.imageURL != nil { height += Tokens.space2 + inner * 9 / 16 }
            height += Tokens.space3 + 18
        case (.video, .large):
            height += inner * 9 / 16 + Tokens.space3 + Self.measure(Self.title(preview), inner) + Tokens.space3
                + (Self.chipRows(self.moments, inner).map(\.rect.maxY).max() ?? Self.chipHeight)
        case (.page, .card), (.video, .card):
            // Tauri's card on a phone (link-cards.css, max-width 40rem): the
            // picture across the top, then title, description and the site
            // line with its appearance and open buttons.
            let body = width - Self.side * 2
            height = Self.picture(preview, width) + Self.bodyTop + Self.lines(Self.cardTitle(preview), body, 2)
            if let d = Self.cardDescription(preview) { height += Self.gap + Self.lines(d, body, 2) }
            height += Self.gap + Self.footer + Self.bodyBottom
        default:
            let text = Self.rowText(preview, width)
            height += Self.measure(Self.title(preview), text) + Tokens.space1 + Self.measure(Self.site(preview), text)
            if let d = Self.rowDescription(preview) { height += Tokens.space1 + Self.measure(d, text) }
            if Self.rowPicture(preview) != nil { height = max(height, Self.thumb + Self.pad * 2) }
        }
        size = CGSize(width: width, height: ceil(height))
    }

    private static let bodyTop: CGFloat = 15
    private static let bodyBottom: CGFloat = 13
    private static let side: CGFloat = 17
    private static let gap: CGFloat = 5
    /// The site line: as tall as its 28 pt buttons.
    private static let footer: CGFloat = 28
    private static let button: CGFloat = 28

    /// The stacked card's picture height: the OpenGraph ratio, at most 192 pt.
    private static func picture(_ p: LinkPreview, _ width: CGFloat) -> CGFloat {
        p.imageURL == nil ? 0 : min(ceil(width / 1.91), 192)
    }

    private static func cardTitle(_ p: LinkPreview) -> NSAttributedString {
        NSAttributedString(string: limited(p.title, chars: 110), attributes: [.font: Tokens.inter(16, .semibold), .foregroundColor: Tokens.text])
    }

    private static func cardDescription(_ p: LinkPreview) -> NSAttributedString? {
        guard let d = p.description, !d.isEmpty, d != p.title else { return nil }
        return NSAttributedString(string: limited(d, chars: 140), attributes: [.font: Tokens.inter(15), .foregroundColor: Tokens.textSecondary])
    }

    /// The host a card names beside its site: `lnkd.in`, `github.com`.
    private static func host(_ url: String) -> String {
        let h = URL(string: url)?.host?.lowercased() ?? url
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    /// The site line's words: the site, then its host when that is another name.
    private func siteWords() -> NSAttributedString {
        let host = Self.host(url)
        let site = preview.kind == .video ? ["YouTube", preview.handle].compactMap { $0 }.joined(separator: " · ") : preview.site
        let words = site.lowercased() == host || site.isEmpty ? host : "\(site) · \(host)"
        return NSAttributedString(string: words, attributes: [.font: Tokens.inter(13), .foregroundColor: Tokens.textMuted])
    }

    /// `text` measured to at most `count` lines.
    private static func lines(_ text: NSAttributedString, _ width: CGFloat, _ count: Int) -> CGFloat {
        let font = text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont ?? Tokens.inter(15)
        return min(measure(text, width), ceil(font.lineHeight * CGFloat(count)))
    }

    /// Whether this card draws Tauri's stacked phone layout.
    var stacked: Bool { layout == .card && (preview.kind == .page || preview.kind == .video) }

    /// The appearance and open buttons, from the card's top-left (a 44 pt
    /// hit area each, as Tauri's footer buttons).
    var buttons: (appearance: CGRect, open: CGRect)? {
        guard stacked else { return nil }
        let y = size.height - Self.bodyBottom - Self.footer
        let open = CGRect(x: size.width - Self.side - Self.button, y: y, width: Self.button, height: Self.button)
        let look = open.offsetBy(dx: -Self.button - Tokens.space2, dy: 0)
        return (look.insetBy(dx: -8, dy: -8), open.insetBy(dx: -8, dy: -8))
    }

    /// The picture a row shows on its left: the page's image, the post's
    /// photo (else the author's face), the video's thumbnail.
    private static func rowPicture(_ p: LinkPreview) -> String? {
        p.kind == .post ? (p.imageURL ?? p.avatarURL) : p.imageURL
    }

    private static func rowText(_ p: LinkPreview, _ width: CGFloat) -> CGFloat {
        width - pad * 2 - (rowPicture(p) != nil ? thumb + pad : 0)
    }

    private static func measure(_ s: NSAttributedString, _ width: CGFloat) -> CGFloat {
        ceil(s.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil).height)
    }

    /// A row's title: a post reads as its words.
    private static func title(_ p: LinkPreview) -> NSAttributedString {
        NSAttributedString(string: limited(p.title, chars: 110), attributes: [.font: Tokens.inter(15, .semibold), .foregroundColor: Tokens.text])
    }

    private static func rowTitle(_ p: LinkPreview) -> NSAttributedString {
        guard p.kind == .post, let words = p.description, !words.isEmpty else { return title(p) }
        return NSAttributedString(string: limited(words, chars: 110), attributes: [.font: Tokens.inter(15, .semibold), .foregroundColor: Tokens.text])
    }

    private static func description(_ p: LinkPreview) -> NSAttributedString? {
        guard let d = p.description, !d.isEmpty else { return nil }
        let post = p.kind == .post
        // A post shows its whole text, as Tauri's card does (post-embeds.css: no clamp).
        return NSAttributedString(string: post ? d.replacingOccurrences(of: "\n\n", with: "\n") : limited(d, chars: 140), attributes: [
            .font: Tokens.inter(post ? 15 : 13), .foregroundColor: post ? Tokens.text : Tokens.textSecondary,
        ])
    }

    private static func rowDescription(_ p: LinkPreview) -> NSAttributedString? {
        p.kind == .page ? description(p) : nil
    }

    /// The source line: "stripe.com", "Ada Lovelace · @ada · x.com", "YouTube · Channel".
    private static func site(_ p: LinkPreview) -> NSAttributedString {
        let text: String = switch p.kind {
        case .page: p.site
        case .post: [p.title, p.handle.map { "@" + $0 }, "x.com"].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        case .video: ["YouTube", p.handle].compactMap { $0 }.joined(separator: " · ")
        }
        return NSAttributedString(string: text, attributes: [.font: Tokens.inter(13), .foregroundColor: Tokens.textMuted])
    }

    /// Long text cut at a word with an ellipsis, so the card's height is known.
    private static func limited(_ text: String, chars: Int) -> String {
        let flat = text.replacingOccurrences(of: "\n\n", with: "\n")
        guard flat.count > chars else { return flat }
        let cut = flat.prefix(chars)
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
    }

    /// The card's frame from the top-left of its paragraph's fragment.
    var frame: CGRect { CGRect(x: indent, y: Tokens.space1, width: size.width, height: size.height) }

    /// A video preview's picture, from the card's top-left: where its player plays.
    var playerRect: CGRect? {
        guard preview.kind == .video, layout == .large else { return nil }
        let w = size.width - Self.pad * 2
        return CGRect(x: Self.pad, y: Self.pad, width: w, height: w * 9 / 16)
    }

    /// What a video preview's chips do: play from a moment, or save one.
    enum Chip: Equatable { case moment(Int), save }

    /// The chips under a video preview, from the card's top-left.
    var chips: [(chip: Chip, label: String, rect: CGRect)] {
        guard preview.kind == .video, layout == .large else { return [] }
        let laid = Self.chipRows(moments, size.width - Self.pad * 2)
        let top = size.height - Self.pad - (laid.map(\.rect.maxY).max() ?? 0)
        return laid.map { ($0.chip, $0.label, $0.rect.offsetBy(dx: Self.pad, dy: top)) }
    }

    /// Every saved moment, then Save moment, wrapping onto new rows: from
    /// the row's top-left, `width` wide.
    static func chipRows(_ moments: [(seconds: Int, label: String)], _ width: CGFloat) -> [(chip: Chip, label: String, rect: CGRect)] {
        let font = Tokens.inter(13, .medium)
        var x: CGFloat = 0, y: CGFloat = 0
        var out: [(Chip, String, CGRect)] = []
        let items = moments.map { (Chip.moment($0.seconds), ([LinkLooks.clock($0.seconds), $0.label].filter { !$0.isEmpty }).joined(separator: " ")) } + [(Chip.save, "+ Save moment")]
        for (chip, label) in items {
            let w = min(ceil((label as NSString).size(withAttributes: [.font: font]).width) + Tokens.space3 * 2, width)
            if x > 0, x + w > width {
                x = 0
                y += chipHeight + Tokens.space2
            }
            out.append((chip, label, CGRect(x: x, y: y, width: w, height: chipHeight)))
            x += w + Tokens.space2
        }
        return out
    }

    func draw(at origin: CGPoint, images: EditorImages?, traits: UITraitCollection) {
        let rect = frame.offsetBy(dx: origin.x, dy: origin.y)
        Tokens.surfaceHover.resolvedColor(with: traits).setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: Tokens.radiusXl).fill()
        let inner = rect.insetBy(dx: Self.pad, dy: Self.pad)
        func picture(_ source: String?, in frame: CGRect, round: Bool, initials: String? = nil) {
            let path = round ? UIBezierPath(ovalIn: frame) : UIBezierPath(roundedRect: frame, cornerRadius: Tokens.radiusLg)
            guard let source, let image = images?.image(source, filling: frame.size) else {
                // No picture yet (or none at all): the author's initials, never an empty circle.
                if round, let initials, !initials.isEmpty {
                    Initials.drawDisc(initials, in: frame, traits: traits)
                } else {
                    Tokens.surfaceActive.resolvedColor(with: traits).setFill()
                    path.fill()
                }
                return
            }
            UIGraphicsGetCurrentContext()?.saveGState()
            path.addClip()
            let scale = max(frame.width / image.size.width, frame.height / image.size.height)
            let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: CGRect(x: frame.midX - drawn.width / 2, y: frame.midY - drawn.height / 2, width: drawn.width, height: drawn.height))
            UIGraphicsGetCurrentContext()?.restoreGState()
        }
        func text(_ s: NSAttributedString, at y: CGFloat, x: CGFloat = inner.minX, width: CGFloat = inner.width) -> CGFloat {
            let h = Self.measure(s, width)
            s.draw(with: CGRect(x: x, y: y, width: width, height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            return y + h
        }
        func play(in frame: CGRect, size d: CGFloat) {
            let disc = CGRect(x: frame.midX - d / 2, y: frame.midY - d / 2, width: d, height: d)
            Tokens.scrim.withAlphaComponent(0.55).setFill()
            UIBezierPath(ovalIn: disc).fill()
            let g = d * 0.46
            UIImage.kore("Play", size: g)?.withTintColor(Tokens.textOnAccent, renderingMode: .alwaysOriginal)
                .draw(in: CGRect(x: disc.midX - g / 2 + d * 0.03, y: disc.midY - g / 2, width: g, height: g))
        }
        switch (preview.kind, layout) {
        case (_, .compact):
            let line = NSMutableParagraphStyle()
            line.lineBreakMode = .byTruncatingTail
            let site = Self.site(preview)
            let room = inner.width - min(site.size().width, 110) - Tokens.space2
            NSAttributedString(string: preview.kind == .post ? (preview.description ?? preview.title) : preview.title,
                               attributes: [.font: Tokens.inter(15, .semibold), .foregroundColor: Tokens.text, .paragraphStyle: line])
                .draw(with: CGRect(x: inner.minX, y: inner.minY, width: room, height: 20), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            site.draw(with: CGRect(x: inner.maxX - min(site.size().width, 110), y: inner.minY + 2, width: 110, height: 18), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        case (.page, .large) where preview.imageURL != nil:
            let thumb = CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: inner.width * 9 / 16)
            picture(preview.imageURL, in: thumb, round: false)
            var y = text(Self.title(preview), at: thumb.maxY + Tokens.space2) + Tokens.space1
            if let d = Self.description(preview) { y = text(d, at: y) + Tokens.space1 }
            _ = text(Self.site(preview), at: y)
        case (.video, .large):
            let thumb = CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: inner.width * 9 / 16)
            picture(preview.imageURL, in: thumb, round: false)
            play(in: thumb, size: 56)
            _ = text(Self.title(preview), at: thumb.maxY + Tokens.space3)
            let chipFont = Tokens.inter(13, .medium)
            for (chip, label, r) in chips {
                let chipRect = r.offsetBy(dx: rect.minX, dy: rect.minY)
                (chip == .save ? Tokens.surfaceActive : Tokens.accentSoft).resolvedColor(with: traits).setFill()
                UIBezierPath(roundedRect: chipRect, cornerRadius: chipRect.height / 2).fill()
                let ink = (chip == .save ? Tokens.text : Tokens.accentSoftText).resolvedColor(with: traits)
                let s = NSAttributedString(string: label, attributes: [.font: chipFont, .foregroundColor: ink])
                let sz = s.size()
                s.draw(with: CGRect(x: chipRect.minX + Tokens.space3, y: chipRect.midY - sz.height / 2, width: chipRect.width - Tokens.space3 * 2, height: sz.height),
                       options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            }
        case (.post, .large):
            picture(preview.avatarURL, in: CGRect(x: inner.minX, y: inner.minY, width: Self.face, height: Self.face), round: true, initials: Initials.of(preview.title.isEmpty ? (preview.handle ?? "") : preview.title))
            let name = NSAttributedString(string: preview.title, attributes: [.font: Tokens.inter(15, .semibold), .foregroundColor: Tokens.text])
            let handle = NSAttributedString(string: "@" + (preview.handle ?? ""), attributes: [.font: Tokens.inter(13), .foregroundColor: Tokens.textMuted])
            let x = inner.minX + Self.face + Tokens.space2
            let after = text(name, at: inner.minY, x: x, width: inner.width - Self.face - Tokens.space2 - 28)
            _ = text(handle, at: after, x: x, width: inner.width - Self.face - Tokens.space2 - 28)
            // X's mark, top right, as the post reads on X.
            NSAttributedString(string: "𝕏", attributes: [.font: Tokens.inter(18, .semibold), .foregroundColor: Tokens.textMuted.resolvedColor(with: traits)])
                .draw(at: CGPoint(x: inner.maxX - 16, y: inner.minY + 6))
            var y = inner.minY + Self.face + Tokens.space2
            if let d = Self.description(preview) { y = text(d, at: y) + Tokens.space2 }
            if preview.imageURL != nil {
                let photo = CGRect(x: inner.minX, y: y, width: inner.width, height: inner.width * 9 / 16)
                picture(preview.imageURL, in: photo, round: false)
            }
            let foot = inner.maxY - 18
            if let stats = preview.stats {
                NSAttributedString(string: stats, attributes: [.font: Tokens.inter(13), .foregroundColor: Tokens.textMuted]).draw(at: CGPoint(x: inner.minX, y: foot))
            }
            let open = NSAttributedString(string: "Open in X", attributes: [.font: Tokens.inter(13, .medium), .foregroundColor: Tokens.accent])
            open.draw(at: CGPoint(x: inner.maxX - open.size().width, y: foot))
        case (.page, .card), (.video, .card):
            let top = Self.picture(preview, rect.width)
            if top > 0 {
                let frame = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: top)
                UIGraphicsGetCurrentContext()?.saveGState()
                UIBezierPath(roundedRect: rect, cornerRadius: Tokens.radiusXl).addClip()
                picture(preview.imageURL, in: frame, round: false)
                UIGraphicsGetCurrentContext()?.restoreGState()
                if preview.kind == .video { play(in: frame, size: 56) }
            }
            let body = CGRect(x: rect.minX + Self.side, y: rect.minY + top + Self.bodyTop, width: rect.width - Self.side * 2, height: 0)
            let title = Self.cardTitle(preview)
            var y = body.minY
            title.draw(with: CGRect(x: body.minX, y: y, width: body.width, height: Self.lines(title, body.width, 2)), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            y += Self.lines(title, body.width, 2)
            if let d = Self.cardDescription(preview) {
                y += Self.gap
                d.draw(with: CGRect(x: body.minX, y: y, width: body.width, height: Self.lines(d, body.width, 2)), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
                y += Self.lines(d, body.width, 2)
            }
            // The site line: its mark, its name and host, then the buttons.
            let foot = rect.maxY - Self.bodyBottom - Self.footer
            var x = body.minX
            let mark: CGFloat = 17
            let markRect = CGRect(x: x, y: foot + (Self.footer - mark) / 2, width: mark, height: mark)
            if URL(string: url).map(LinkIDs.isLinkedIn) == true, let logo = UIImage(named: "Brand-linkedin") {
                logo.draw(in: markRect)
                x += mark + 7
            } else if let icon = preview.iconURL, let image = images?.image(icon, filling: markRect.size) {
                UIGraphicsGetCurrentContext()?.saveGState()
                UIBezierPath(roundedRect: markRect, cornerRadius: 3).addClip()
                image.draw(in: markRect)
                UIGraphicsGetCurrentContext()?.restoreGState()
                x += mark + 7
            }
            let ink = Tokens.textSecondary.resolvedColor(with: traits)
            let room = body.maxX - Self.button * 2 - Tokens.space2 - Tokens.space2 - x
            let words = siteWords()
            let line = NSMutableParagraphStyle()
            line.lineBreakMode = .byTruncatingTail
            let site = NSMutableAttributedString(attributedString: words)
            site.addAttribute(.paragraphStyle, value: line, range: NSRange(location: 0, length: site.length))
            let h = ceil(words.size().height)
            site.draw(with: CGRect(x: x, y: foot + (Self.footer - h) / 2, width: max(0, room), height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            if let buttons {
                for (frame, name) in [(buttons.appearance, "Sym-card"), (buttons.open, "ExternalLink")] {
                    let r = frame.insetBy(dx: 8, dy: 8).offsetBy(dx: rect.minX, dy: rect.minY)
                    UIImage.kore(name, size: 16)?.withTintColor(ink, renderingMode: .alwaysOriginal)
                        .draw(in: CGRect(x: r.midX - 8, y: r.midY - 8, width: 16, height: 16))
                }
            }
        default:
            // A row: the picture on the left, the words beside it.
            var x = inner.minX
            if let source = Self.rowPicture(preview) {
                let thumb = CGRect(x: inner.minX, y: inner.minY, width: Self.thumb, height: Self.thumb)
                picture(source, in: thumb, round: false)
                if preview.kind == .video { play(in: thumb, size: 28) }
                x += Self.thumb + Self.pad
            }
            let width = inner.maxX - x
            var y = text(Self.rowTitle(preview), at: inner.minY, x: x, width: width) + Tokens.space1
            if let d = Self.rowDescription(preview) { y = text(d, at: y, x: x, width: width) + Tokens.space1 }
            _ = text(Self.site(preview), at: y, x: x, width: width)
        }
    }
}

/// One or two letters for a person with no picture: "Ada Lovelace" → "AL".
enum Initials {
    static func of(_ name: String) -> String {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return String(words.prefix(2).compactMap(\.first)).uppercased()
    }

    /// A round face with no picture: the initials in the accent on an
    /// accent-tinted disc (a disc alone when there are no letters).
    static func drawDisc(_ initials: String, in frame: CGRect, traits: UITraitCollection) {
        Tokens.accentSoft.resolvedColor(with: traits).setFill()
        UIBezierPath(ovalIn: frame).fill()
        guard !initials.isEmpty else { return }
        let mark = NSAttributedString(string: initials, attributes: [.font: Tokens.inter(frame.height * 0.4, .semibold), .foregroundColor: Tokens.accent.resolvedColor(with: traits)])
        let size = mark.size()
        mark.draw(at: CGPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2))
    }
}
