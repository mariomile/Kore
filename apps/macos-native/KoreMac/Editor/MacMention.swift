import AppKit

/// A mention's pill (the iPhone's `.mention` chip): its address, and
/// whether its site icon may be fetched (never in a `private: true` note).
final class MacMention: NSObject {
    let href: String
    let icons: Bool
    init(href: String, icons: Bool) { self.href = href; self.icons = icons }

    static let icon: CGFloat = 18
    static let pad: CGFloat = 8
    static let gap: CGFloat = 3
    /// From the pill's left edge to its words: the inset, the tile, the gap.
    static let lead: CGFloat = 4 + icon + gap
    /// Room between the words before the link and its pill.
    static let outside: CGFloat = 4

    /// The site's icon: its preview's once known (YouTube's mark for a saved
    /// moment), else the site's own `/favicon.ico`, as Tauri's mentionFavicon
    /// asks (x.com's is the X logo, never a letter).
    var favicon: String? {
        guard icons else { return nil }
        return LinkLooks.favicon(for: href) ?? URL(string: "/favicon.ico", relativeTo: URL(string: href))?.absoluteString
    }
    /// The letter the tile shows until the icon arrives.
    var letter: String { LinkLooks.moment(href) != nil ? "Y" : String(LinkLooks.host(href).prefix(1)).uppercased() }

    override func isEqual(_ object: Any?) -> Bool {
        (object as? MacMention).map { $0.href == href && $0.icons == icons } ?? false
    }
    override var hash: Int { href.hashValue }
}

extension MacMarkdownStyler {
    /// A named web link away from the caret is a mention (Tauri's Mention
    /// look, links-storage.md): a pill with the site's icon before the
    /// words, in the text's own ink. Words that are the address, a link in
    /// a heading and a picture's link read as a plain link.
    func mention(_ s: NSTextStorage, _ text: NSString, link r: NSRange, label: NSRange, href: String, active: Bool, base: NSFont) {
        guard !active, label.length > 0, base.pointSize <= Self.bodySize + 0.5, href.lowercased().hasPrefix("http"),
              !(r.location > 0 && text.character(at: r.location - 1) == 33),
              !LinkLooks.namesItself(text.substring(with: label), href) else { return }
        s.addAttributes([.foregroundColor: MacTokens.ns(.text), .macChip: MacChip.mention.rawValue,
                         .macMention: MacMention(href: href, icons: previewsAllowed)], range: label)
        // Medium, as a mention reads; bold words in it stay bolder.
        s.enumerateAttribute(.font, in: label) { value, run, _ in
            let font = value as? NSFont
            if let font, font.pointSize <= 1 { return }
            let heavy = font.map { NSFontManager.shared.weight(of: $0) >= 8 } ?? false
            s.addAttribute(.font, value: MacAppearance.noteFont(base.pointSize, heavy ? .bold : .medium), range: run)
        }
        // The room for the icon tile, and a word space clear of the words
        // before (`outside`): on the letter before the link, as the tag
        // chips' pad is (a hidden `[`'s 0.01 pt glyph gives back only part
        // of a kern, CI shot 2026-12-20); on the `[` when the link opens its line.
        let before = r.location - 1
        let visible = before >= 0 && !CharacterSet.newlines.contains(Unicode.Scalar(text.character(at: before)) ?? "\n")
        let room = visible ? NSRange(location: before, length: 1) : NSRange(location: r.location, length: 1)
        let had = visible ? (s.attribute(.kern, at: before, effectiveRange: nil) as? CGFloat) ?? 0 : 0
        // A link that opens its line has no words before it to keep clear of.
        s.addAttribute(.kern, value: had + MacMention.lead + (visible ? MacMention.outside : 0), range: room)
        // The pill's end pad on the last letter.
        let last = NSRange(location: NSMaxRange(label) - 1, length: 1)
        let kern = (s.attribute(.kern, at: last.location, effectiveRange: nil) as? CGFloat) ?? 0
        s.addAttribute(.kern, value: kern + MacMention.pad, range: last)
    }
}

extension MacMarkerFragment {
    /// A mention's round pill on each line its words sit on, the site's
    /// icon (or its letter, until the icon arrives) on the first.
    func drawMention(_ mention: MacMention, _ range: NSRange, fill: CGColor, at point: CGPoint, in context: CGContext) {
        let font = MacTokens.inter(MacMarkdownStyler.bodySize)
        let height = font.ascender - font.descender + 6
        for line in textLineFragments {
            let span = NSIntersectionRange(line.characterRange, range)
            guard span.length > 0 else { continue }
            let first = span.location == range.location
            let left = line.typographicBounds.minX
            // Never left of the line's start: a mention that opens its line
            // starts on the text column, as Tauri's inline pill does, and
            // the block grip stays clear of it.
            let start = left + line.locationForCharacter(at: line.characterRange.location).x
            let x0 = max(start, left + line.locationForCharacter(at: span.location).x - (first ? MacMention.lead : MacMention.pad))
            let x1 = left + line.locationForCharacter(at: NSMaxRange(span)).x
            let baseline = line.typographicBounds.minY + line.glyphOrigin.y
            let midY = baseline - font.capHeight / 2
            let pill = CGRect(x: point.x + x0, y: point.y + midY - height / 2, width: x1 - x0, height: height)
            context.setFillColor(fill)
            context.addPath(CGPath(roundedRect: pill, cornerWidth: height / 2, cornerHeight: height / 2, transform: nil))
            context.fillPath()
            guard first else { continue }
            let tile = CGRect(x: pill.minX + 4, y: pill.midY - MacMention.icon / 2, width: MacMention.icon, height: MacMention.icon)
            let shape = CGPath(roundedRect: tile, cornerWidth: 5, cornerHeight: 5, transform: nil)
            let previous = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            defer { NSGraphicsContext.current = previous }
            if let source = mention.favicon, let icon = MacWebImages.shared.image(source) {
                context.saveGState()
                context.addPath(shape); context.clip()
                icon.draw(in: tile, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
                context.restoreGState()
            } else {
                var tileFill = NSColor.white.cgColor, letterInk = NSColor.gray
                (host?.effectiveAppearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
                    tileFill = MacTokens.ns(.surface).cgColor
                    letterInk = MacTokens.ns(.textSecondary)
                }
                context.setFillColor(tileFill)
                context.addPath(shape); context.fillPath()
                let mark = NSAttributedString(string: mention.letter, attributes: [.font: MacTokens.inter(11, .semibold), .foregroundColor: letterInk])
                let size = mark.size()
                mark.draw(at: CGPoint(x: tile.midX - size.width / 2, y: tile.midY - size.height / 2))
            }
        }
    }
}
