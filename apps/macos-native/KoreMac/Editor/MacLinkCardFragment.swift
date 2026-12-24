import AppKit

/// The picture a page's Preview shows across its card's top (Tauri's large
/// card, link-cards.css): the OpenGraph ratio, at most 22rem.
final class MacCardPicture: NSObject {
    let source: String
    let height: CGFloat

    /// Nil when the page has no picture, or none is known yet.
    init?(of url: String, column: CGFloat) {
        guard column > 0, let source = LinkPreviews.shared.preview(url)?.imageURL else { return nil }
        self.source = source
        height = min((column / 1.91).rounded(.up), 352)
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? MacCardPicture else { return false }
        return other.source == source && other.height == height
    }

    override var hash: Int { source.hashValue }
}

/// A link on its own line, drawn as Kore's link card (link-card-plugin.ts):
/// the site's title over its description, the site under them, on a
/// rounded sunken card. The preview arrives once and is kept for a week.
final class MacLinkCardFragment: NSTextLayoutFragment {
    var url = ""
    /// The page's picture across the top: a Preview's (`layout: large`).
    var picture: MacCardPicture?
    private var height: CGFloat { MacMarkdownStyler.cardHeight(under: picture) }

    /// The block gap over the card, part of the fragment.
    private var gap: CGFloat { textLineFragments.first?.typographicBounds.minY ?? 0 }

    /// Where the card draws, in the text container.
    var cardRect: CGRect {
        CGRect(x: 0, y: layoutFragmentFrame.minY + gap, width: textLayoutManager?.textContainer?.size.width ?? layoutFragmentFrame.width,
               height: height)
    }

    override var renderingSurfaceBounds: CGRect {
        let frame = layoutFragmentFrame
        return CGRect(x: 0, y: 0, width: max(frame.width, textLayoutManager?.textContainer?.size.width ?? frame.width), height: frame.height)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        let width = max(0, (textLayoutManager?.textContainer?.size.width ?? layoutFragmentFrame.width))
        let card = CGRect(x: point.x, y: point.y + gap, width: width, height: height)
        let box = CGRect(x: card.minX, y: card.maxY - MacMarkdownStyler.cardHeight, width: width, height: MacMarkdownStyler.cardHeight)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.current = previous }
        let path = NSBezierPath(roundedRect: card, xRadius: 12, yRadius: 12)
        MacTokens.ns(.surfaceApp).setFill()
        path.fill()
        if let picture {
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            MacPostEmbed.picture(picture.source, in: CGRect(x: card.minX, y: card.minY, width: width, height: picture.height), radius: 0, images: .shared)
            NSGraphicsContext.restoreGraphicsState()
        }
        MacTokens.ns(.textMuted).withAlphaComponent(0.18).setStroke()
        path.lineWidth = 1
        path.stroke()

        let preview = LinkPreviews.shared.preview(url)
        let host = LinkLooks.host(url)
        let icon = NSImage(named: "Globe")
        let tile = CGRect(x: box.minX + 14, y: box.midY - 16, width: 32, height: 32)
        MacTokens.ns(.surface).setFill()
        NSBezierPath(roundedRect: tile, xRadius: 8, yRadius: 8).fill()
        if let icon {
            let ink = MacTokens.ns(.textSecondary)
            let tinted = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
                icon.draw(in: rect)
                ink.set()
                rect.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: CGRect(x: tile.midX - 8, y: tile.midY - 8, width: 16, height: 16), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let left = tile.maxX + 12
        let room = max(0, box.maxX - left - 14)
        let title = (preview?.title).flatMap { $0.isEmpty ? nil : $0 } ?? host
        let detail = preview?.description.flatMap { $0.isEmpty ? nil : $0 }
        let line = NSMutableParagraphStyle()
        line.lineBreakMode = .byTruncatingTail
        let titleAttrs: [NSAttributedString.Key: Any] = [.font: MacTokens.inter(MacTokens.textSm, .medium), .foregroundColor: MacTokens.ns(.text), .paragraphStyle: line]
        let mutedAttrs: [NSAttributedString.Key: Any] = [.font: MacTokens.inter(MacTokens.textXs), .foregroundColor: MacTokens.ns(.textMuted), .paragraphStyle: line]
        let rows: [(String, [NSAttributedString.Key: Any])] = [(title, titleAttrs)] + (detail.map { [($0, mutedAttrs)] } ?? []) + [(host, mutedAttrs)]
        let rowHeight: CGFloat = 17
        var y = box.midY - CGFloat(rows.count) * rowHeight / 2
        for (text, attrs) in rows {
            (text as NSString).draw(with: CGRect(x: left, y: y, width: room, height: rowHeight), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
            y += rowHeight
        }
    }
}
