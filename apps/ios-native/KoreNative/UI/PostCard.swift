import UIKit

/// An X post drawn whole, as Meowdown's card draws it in Tauri
/// (post-embeds.css over Meowdown's own theme): the author's round face, the
/// name over the handle, the date top right, `Replying to @x`, every word
/// with its line breaks, the photos at their own ratio (a grid past one),
/// and the quoted post as a card inside the card. One walk both measures and
/// draws, so the room a card keeps is the room it paints.
enum PostCard {
    /// Tauri's card takes the text column, up to 40rem.
    static let maxWidth: CGFloat = 640

    private static var pad: CGFloat { Tokens.space4 }
    private static var quotePad: CGFloat { Tokens.space3 }
    /// The card's outline, and the quoted card's.
    private static let hairline: CGFloat = 1
    private static let face: CGFloat = 40
    private static let quoteFace: CGFloat = 22
    /// Kore's `--_media-height`: 20rem, 10rem in a quoted post.
    private static let mediaHeight: CGFloat = 320
    private static let quoteMediaHeight: CGFloat = 160
    /// A quoted post's photos: one 4rem thumbnail beside its words.
    private static let thumb: CGFloat = 64

    /// The card's height at `width`.
    static func height(_ post: PostSnapshot, width: CGFloat) -> CGFloat {
        let inset = pad + hairline
        let inner = max(0, min(width, maxWidth) - inset * 2)
        return ceil(inset * 2 + lay(post, x: 0, y: 0, width: inner, quoted: false, pen: nil))
    }

    /// Draws the card filling `rect` (as tall as `height` says).
    static func draw(_ post: PostSnapshot, in rect: CGRect, images: EditorImages?, traits: UITraitCollection) {
        let pen = Pen(images: images, traits: traits)
        outline(rect, radius: Tokens.radiusXl, pen)
        let inset = pad + hairline
        _ = lay(post, x: rect.minX + inset, y: rect.minY + inset, width: max(0, rect.width - inset * 2), quoted: false, pen: pen)
    }

    // MARK: Type (Meowdown's sizes, in ems of the note's own body)

    private static func em(_ k: CGFloat) -> CGFloat { (Tokens.bodySize * k).rounded() }

    private static func words(_ post: PostSnapshot, quoted: Bool, traits: UITraitCollection?) -> NSAttributedString {
        let size = quoted ? em(0.9375) : Tokens.bodySize
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = (size * 1.5).rounded()
        p.maximumLineHeight = p.minimumLineHeight
        // A quoted post's blank lines fold into one break, as Meowdown folds them.
        let text = quoted ? post.text.replacingOccurrences(of: "\n{2,}", with: "\n", options: .regularExpression) : post.text
        return NSAttributedString(string: text, attributes: [
            .font: Tokens.prose(size), .paragraphStyle: p,
            .foregroundColor: traits.map { Tokens.text.resolvedColor(with: $0) } ?? Tokens.text,
        ])
    }

    private static func measure(_ s: NSAttributedString, _ width: CGFloat) -> CGFloat {
        guard s.length > 0, width > 0 else { return 0 }
        return ceil(s.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
    }

    // MARK: Layout

    /// The author row: the face beside the name over the handle (a quoted
    /// post's on one line).
    private static func headerHeight(_ post: PostSnapshot, quoted: Bool) -> CGFloat {
        if quoted { return max(quoteFace, em(1.375)) }
        let rows = em(1.3) + (post.handle == nil ? 0 : (em(0.9375) * 1.3).rounded())
        return max(post.avatar == nil ? 0 : face, rows)
    }

    /// The room a post's media takes: one keeps its own ratio at the media
    /// height (never wider than the card), more share a grid that tall.
    private static func mediaSize(_ media: [PostSnapshot.Media], _ width: CGFloat, quoted: Bool) -> CGSize {
        guard let first = media.first else { return .zero }
        let height = quoted ? quoteMediaHeight : mediaHeight
        if media.count == 1 {
            let ratio = CGFloat(first.ratio)
            let w = min(width, height * ratio)
            return CGSize(width: w.rounded(), height: (w / ratio).rounded())
        }
        return CGSize(width: min(width, height * 2), height: height)
    }

    /// A quoted post with photos only shows them as one thumbnail beside its words.
    private static func thumbed(_ post: PostSnapshot, quoted: Bool) -> Bool {
        quoted && !post.media.isEmpty && !post.media.contains(where: \.video)
    }

    /// Meowdown's grid: two columns, a third photo's first tile two rows tall.
    private static func tiles(_ count: Int, in frame: CGRect) -> [CGRect] {
        let gap: CGFloat = 2
        let half = (frame.width - gap) / 2, halfH = (frame.height - gap) / 2
        let left = CGRect(x: frame.minX, y: frame.minY, width: half, height: frame.height)
        let rightX = frame.minX + half + gap
        switch count {
        case ...1: return [frame]
        case 2: return [left, CGRect(x: rightX, y: frame.minY, width: half, height: frame.height)]
        case 3: return [left, CGRect(x: rightX, y: frame.minY, width: half, height: halfH), CGRect(x: rightX, y: frame.minY + halfH + gap, width: half, height: halfH)]
        default:
            return (0..<4).map { i in
                CGRect(x: i % 2 == 0 ? frame.minX : rightX, y: frame.minY + CGFloat(i / 2) * (halfH + gap), width: half, height: halfH)
            }
        }
    }

    /// Walks the post down from `y`, `width` wide, and returns where it
    /// ends. With a pen it draws each part where it measured it.
    private static func lay(_ post: PostSnapshot, x: CGFloat, y top: CGFloat, width: CGFloat, quoted: Bool, pen: Pen?) -> CGFloat {
        let header = headerHeight(post, quoted: quoted)
        if let pen { drawHeader(post, x: x, y: top, width: width, height: header, quoted: quoted, pen) }
        var y = top + header

        if let reply = post.replyTo, !quoted {
            y += 10
            let size = em(0.875)
            let row = (size * 1.45).rounded()
            if let pen { line("Replying to @" + reply, Tokens.prose(size), Tokens.textMuted, CGRect(x: x, y: y, width: width, height: row), pen) }
            y += row
        }

        let aside = thumbed(post, quoted: quoted)
        let text = words(post, quoted: quoted, traits: pen?.traits)
        let room = aside ? max(0, width - thumb - Tokens.space3) : width
        let row = y
        if text.length > 0 {
            y += quoted ? 4 : (post.replyTo == nil ? 12 : 6)
            let h = measure(text, room)
            if pen != nil {
                text.draw(with: CGRect(x: x, y: y, width: room, height: h), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            }
            y += h
        }

        if aside {
            // The first photo, its count over the corner when there are more.
            let frame = CGRect(x: x + width - thumb, y: row + 6, width: thumb, height: thumb)
            if let pen, let first = post.media.first {
                picture(first.url, in: frame, radius: Tokens.radiusMd, portrait: first.ratio < 1, pen)
                if post.media.count > 1 { badge(String(post.media.count), in: frame, pen) }
            }
            y = max(y, frame.maxY)
        } else if !post.media.isEmpty {
            y += quoted ? 8 : 12
            let area = mediaSize(post.media, width, quoted: quoted)
            let frame = CGRect(x: x, y: y, width: area.width, height: area.height)
            if let pen {
                // The grid is one rounded block, a single photo its own.
                let context = UIGraphicsGetCurrentContext()
                context?.saveGState()
                UIBezierPath(roundedRect: frame, cornerRadius: quoted ? Tokens.radiusMd : Tokens.radiusLg).addClip()
                for (media, tile) in zip(post.media, tiles(post.media.count, in: frame)) {
                    picture(media.url, in: tile, radius: 0, portrait: media.ratio < 1, pen)
                    if media.video { play(in: tile, size: quoted ? 27 : 36, pen) }
                }
                context?.restoreGState()
            }
            y = frame.maxY
        }

        if let quote = post.quote, !quoted {
            y += 12
            let inset = quotePad + hairline
            let end = lay(quote, x: x + inset, y: y + inset, width: max(0, width - inset * 2), quoted: true, pen: pen) + inset
            if let pen { outline(CGRect(x: x, y: y, width: width, height: end - y), radius: Tokens.radiusLg, pen) }
            y = end
        }
        return y
    }

    // MARK: Drawing

    private struct Pen {
        let images: EditorImages?
        let traits: UITraitCollection
    }

    /// The card's edge: a hairline in the rule ink, no fill.
    private static func outline(_ rect: CGRect, radius: CGFloat, _ pen: Pen) {
        let path = UIBezierPath(roundedRect: rect.insetBy(dx: hairline / 2, dy: hairline / 2), cornerRadius: radius)
        path.lineWidth = hairline
        Tokens.rule.resolvedColor(with: pen.traits).setStroke()
        path.stroke()
    }

    /// One line, cut with an ellipsis, centred in its row.
    private static func line(_ text: String, _ font: UIFont, _ color: UIColor, _ row: CGRect, _ pen: Pen) {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        let h = ceil(font.lineHeight)
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color.resolvedColor(with: pen.traits), .paragraphStyle: p])
            .draw(with: CGRect(x: row.minX, y: row.midY - h / 2, width: row.width, height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
    }

    private static func width(_ text: String, _ font: UIFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    private static func drawHeader(_ post: PostSnapshot, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, quoted: Bool, _ pen: Pen) {
        var left = x
        if let avatar = post.avatar {
            let side = quoted ? quoteFace : face
            let frame = CGRect(x: x, y: y + (height - side) / 2, width: side, height: side)
            // Until the face arrives: the author's initials, never an empty circle.
            if pen.images?.image(avatar, filling: frame.size) == nil {
                Initials.drawDisc(Initials.of(post.name), in: frame, traits: pen.traits)
            } else {
                picture(avatar, in: frame, radius: side / 2, portrait: false, pen)
            }
            left = frame.maxX + 10
        }
        // The date sits top right; the name and handle take what is left.
        var right = x + width
        if let created = post.created {
            let font = Tokens.prose(em(0.8125))
            let label = PostSnapshot.dateLabel(created)
            let w = min(width, Self.width(label, font))
            let row = quoted ? height : em(1.3)
            line(label, font, Tokens.textMuted, CGRect(x: right - w, y: y, width: w, height: row), pen)
            right -= w + 4
        }
        let room = max(0, right - left)
        let handleFont = Tokens.prose(em(0.9375))
        if quoted {
            // One line: the name, then the handle beside it.
            let nameFont = Tokens.prose(em(0.9375), .semibold)
            let nameWidth = min(room, Self.width(post.name, nameFont))
            line(post.name, nameFont, Tokens.text, CGRect(x: left, y: y, width: nameWidth, height: height), pen)
            if let handle = post.handle, room - nameWidth - 6 > 0 {
                line("@" + handle, handleFont, Tokens.textMuted, CGRect(x: left + nameWidth + 6, y: y, width: room - nameWidth - 6, height: height), pen)
            }
        } else {
            let nameRow = em(1.3), handleRow = (em(0.9375) * 1.3).rounded()
            let rows = nameRow + (post.handle == nil ? 0 : handleRow)
            let top = y + (height - rows) / 2
            line(post.name, Tokens.prose(Tokens.bodySize, .semibold), Tokens.text, CGRect(x: left, y: top, width: room, height: nameRow), pen)
            if let handle = post.handle {
                line("@" + handle, handleFont, Tokens.textMuted, CGRect(x: left, y: top + nameRow, width: room, height: handleRow), pen)
            }
        }
    }

    /// A photo filling `frame` (a portrait one keeps its upper part, as
    /// Meowdown crops it), on the surface tone until it arrives.
    private static func picture(_ source: String, in frame: CGRect, radius: CGFloat, portrait: Bool, _ pen: Pen) {
        let path = UIBezierPath(roundedRect: frame, cornerRadius: radius)
        Tokens.surfaceHover.resolvedColor(with: pen.traits).setFill()
        path.fill()
        guard let image = pen.images?.image(source, filling: frame.size), image.size.width > 0, image.size.height > 0 else { return }
        let context = UIGraphicsGetCurrentContext()
        context?.saveGState()
        path.addClip()
        let scale = max(frame.width / image.size.width, frame.height / image.size.height)
        let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let y = portrait ? frame.minY - (drawn.height - frame.height) * 0.3 : frame.midY - drawn.height / 2
        image.draw(in: CGRect(x: frame.midX - drawn.width / 2, y: y, width: drawn.width, height: drawn.height))
        context?.restoreGState()
    }

    /// A video's play mark over its poster.
    private static func play(in frame: CGRect, size d: CGFloat, _ pen: Pen) {
        let disc = CGRect(x: frame.midX - d / 2, y: frame.midY - d / 2, width: d, height: d)
        Tokens.scrim.withAlphaComponent(0.6).setFill()
        UIBezierPath(ovalIn: disc).fill()
        let g = d * 0.46
        UIImage.kore("Play", size: g)?.withTintColor(Tokens.textOnAccent.resolvedColor(with: pen.traits), renderingMode: .alwaysOriginal)
            .draw(in: CGRect(x: disc.midX - g / 2 + d * 0.03, y: disc.midY - g / 2, width: g, height: g))
    }

    /// How many photos a quoted post has, over its thumbnail's corner.
    private static func badge(_ count: String, in frame: CGRect, _ pen: Pen) {
        let font = Tokens.inter(11, .semibold)
        let w = max(20, width(count, font) + 10)
        let pill = CGRect(x: frame.maxX - 4 - w, y: frame.maxY - 4 - 20, width: w, height: 20)
        Tokens.scrim.withAlphaComponent(0.62).setFill()
        UIBezierPath(roundedRect: pill, cornerRadius: 10).fill()
        let mark = NSAttributedString(string: count, attributes: [.font: font, .foregroundColor: Tokens.textOnAccent.resolvedColor(with: pen.traits)])
        let size = mark.size()
        mark.draw(at: CGPoint(x: pill.midX - size.width / 2, y: pill.midY - size.height / 2))
    }
}
