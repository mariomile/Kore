import UIKit

/// Hands TextKit 2 a `MarkerFragment` for every list paragraph with a hidden marker.
final class EditorLayout: NSObject, NSTextLayoutManagerDelegate {
    weak var host: UITextView?

    func textLayoutManager(
        _ textLayoutManager: NSTextLayoutManager,
        textLayoutFragmentFor location: NSTextLocation,
        in textElement: NSTextElement
    ) -> NSTextLayoutFragment {
        let range = textElement.elementRange
        if let paragraph = textElement as? NSTextParagraph, paragraph.attributedString.length > 0 {
            let first = paragraph.attributedString.attributes(at: 0, effectiveRange: nil)
            let marker = first[.koreMarker] as? ListMarker
            let images = first[.koreImages] as? EmbedImages
            let card = first[.koreCard] as? CardPart
            let linkCard = first[.koreLinkCard] as? LinkCard
            let chips = first[.koreChips] as? DateChips
            let block = first[.koreBlock] as? EmbedBlock
            let page = first[.korePage] as? PageRow
            let fold = first[.koreFold] as? FoldMark
            let byline = first[.koreByline] as? XByline
            let titleIcon = first[.koreTitleIcon] as? TitleIcon
            let divider = first[.koreRule] != nil
            if divider || titleIcon != nil || marker != nil || images != nil || card != nil || linkCard != nil || chips != nil || block != nil || page != nil || fold != nil || byline != nil {
                let fragment = MarkerFragment(textElement: textElement, range: range)
                fragment.marker = marker
                fragment.images = images
                fragment.card = card
                fragment.linkCard = linkCard
                fragment.block = block
                fragment.page = page
                fragment.chips = chips
                fragment.fold = fold
                fragment.byline = byline
                fragment.titleIcon = titleIcon
                fragment.divider = divider
                fragment.host = host
                return fragment
            }
        }
        return NSTextLayoutFragment(textElement: textElement, range: range)
    }
}

/// A list paragraph that draws its checkbox or bullet dot in the gutter left
/// of the text, centred on the first line's cap height. Just after a tick
/// the box springs.
/// A paragraph with picture embeds draws the pictures in the room its
/// paragraph style keeps above the line.
final class MarkerFragment: NSTextLayoutFragment {
    var marker: ListMarker?
    var images: EmbedImages?
    var card: CardPart?
    var linkCard: LinkCard?
    var block: EmbedBlock?
    var page: PageRow?
    var chips: DateChips?
    var fold: FoldMark?
    var byline: XByline?
    var titleIcon: TitleIcon?
    var divider = false
    weak var host: UITextView?

    private static let box: CGFloat = 17
    /// The box of a fold's arrow.
    static let arrow: CGFloat = 24

    /// The text's width (the card spans it).
    private var textWidth: CGFloat {
        guard let host else { return layoutFragmentFrame.width }
        return host.textContainer.size.width - 2 * host.textContainer.lineFragmentPadding
    }

    /// The text column's left edge in this fragment's coordinates, which
    /// start wherever TextKit placed the fragment.
    private var columnLeft: CGFloat {
        -layoutFragmentFrame.minX + (host?.textContainer.lineFragmentPadding ?? 0)
    }

    /// TextKit drops the space before a note's first paragraph. What draws in
    /// that room (a card, a page, a picture, a table's edge) keeps it there
    /// too: without it the next line was drawn over the card and the card,
    /// outside its own fragment, took no tap.
    override var topMargin: CGFloat {
        guard block != nil || page != nil || linkCard != nil || images != nil || card != nil,
              let start = textLayoutManager?.documentRange.location, rangeInElement.location.compare(start) == .orderedSame,
              let style = (textElement as? NSTextParagraph)?.attributedString.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        else { return super.topMargin }
        return style.paragraphSpacingBefore
    }

    /// Seconds since its box was ticked or its fold turned, while that shows.
    private var turnAge: CFTimeInterval? { (host as? NoteTextView)?.turnAge(at: rangeInElement.location) }

    /// The gutter sits left of the text, outside the glyph bounds TextKit
    /// would otherwise clip the drawing to; a springing box reaches a little
    /// above and below the line. Pictures and cards reach across the text.
    override var renderingSurfaceBounds: CGRect {
        var bounds = super.renderingSurfaceBounds.union(CGRect(x: -60, y: -4, width: 120, height: layoutFragmentFrame.height + 8))
        bounds = imageFrames.reduce(bounds) { $0.union($1.rect) }
        if card != nil { bounds = bounds.union(CGRect(x: columnLeft, y: 0, width: textWidth, height: layoutFragmentFrame.height + (card?.last == true ? Tokens.space4 : 1))) }
        if let linkCard { bounds = bounds.union(linkCard.frame.offsetBy(dx: 0, dy: linkCardDrop)) }
        if let blockFrame { bounds = bounds.union(blockFrame) }
        bounds = chipFrames.reduce(bounds) { $0.union($1.rect) }
        if let foldFrame { bounds = bounds.union(foldFrame) }
        if byline != nil || divider { bounds = bounds.union(CGRect(x: columnLeft, y: 0, width: textWidth, height: layoutFragmentFrame.height)) }
        // An open task's pill sits after its words, wherever they end.
        if case .task(let state) = marker?.kind, state.pill != nil { bounds = bounds.union(CGRect(x: columnLeft, y: 0, width: textWidth, height: layoutFragmentFrame.height)) }
        return bounds
    }

    /// Each picture's frame from this fragment's top-left: the ones above
    /// the line stacked in the room kept there, the ones in the line where
    /// their syntax starts, centred on that line. A picture never passes the
    /// column, or its card's inside, when the text narrows for the selection
    /// rings: it draws smaller in the room it was given (`reserved`), so no
    /// line moves and its pixels stay the ones already decoded.
    var imageFrames: [(source: String, rect: CGRect, round: Bool, reserved: CGSize)] {
        guard let images else { return [] }
        // A post's card keeps its inset on the right (`styleEmbeds`); a callout's does not.
        let inPost = card.map { $0.tone == nil } ?? false
        let column = textWidth - images.indent - (inPost ? Tokens.space4 : 0)
        var y = Tokens.space1
        var frames = images.blocks.map { embed in
            defer { y += embed.size.height + Tokens.space2 }
            let fit = min(1, max(0, column) / max(1, embed.size.width))
            let size = CGSize(width: embed.size.width * fit, height: embed.size.height * fit)
            return (embed.source, CGRect(origin: CGPoint(x: columnLeft + images.indent, y: y), size: size), false, embed.decoded)
        }
        for image in images.inline {
            guard let line = textLineFragments.first(where: { NSLocationInRange(image.index, $0.characterRange) }) ?? textLineFragments.last else { continue }
            let bounds = line.typographicBounds
            let x = bounds.minX + line.locationForCharacter(at: image.index).x
            frames.append((image.source, CGRect(x: x, y: bounds.midY - image.size.height / 2, width: image.size.width, height: image.size.height), image.round, image.size))
        }
        return frames
    }

    /// The picture under `point` (in this fragment's own coordinates).
    func imageSource(at point: CGPoint) -> String? {
        if let cells = card?.cells, let origin = cellsOrigin, let cell = cells.fragment(at: CGPoint(x: point.x - origin.x, y: point.y - origin.y)) {
            return (cell.fragment as? MarkerFragment)?.imageSource(at: cell.point)
        }
        return imageFrames.first { $0.rect.insetBy(dx: -4, dy: -4).contains(point) }?.source
    }

    /// The picture under `point` that stands on its own above the line, not in
    /// a card or a table: its embed's place in the paragraph, its frame, and
    /// the room the line gives it.
    func ownPicture(at point: CGPoint) -> (index: Int, frame: CGRect, column: CGFloat)? {
        guard card == nil, let images else { return nil }
        for (embed, frame) in zip(images.blocks, imageFrames) where frame.rect.contains(point) {
            return (embed.index, frame.rect, textWidth - images.indent)
        }
        return nil
    }

    /// Each date chip's frame from this fragment's top-left, where its
    /// link starts, centred on the line's capitals.
    private var chipFrames: [(chip: DateChip, rect: CGRect)] {
        guard let chips else { return [] }
        return chips.chips.compactMap { chip in
            guard let line = textLineFragments.first(where: { NSLocationInRange(chip.index, $0.characterRange) }) ?? textLineFragments.last else { return nil }
            let bounds = line.typographicBounds
            let x = bounds.minX + line.locationForCharacter(at: chip.index).x
            let centerY = bounds.minY + line.glyphOrigin.y - Tokens.inter(Tokens.bodySize).capHeight / 2
            if chip.tone == .tag {
                let end = bounds.minX + line.locationForCharacter(at: min(chip.index + chip.length, NSMaxRange(line.characterRange))).x
                return (chip, CGRect(x: x - DateChip.tagPad, y: centerY - DateChip.height / 2, width: end - x + DateChip.tagPad, height: DateChip.height))
            }
            if chip.tone == .mention {
                // The pill wraps the icon tile before the words and the words.
                let end = bounds.minX + line.locationForCharacter(at: min(chip.index + chip.length, NSMaxRange(line.characterRange))).x
                // A character's location sits halfway through the kern before
                // it (and after it): the room for the icon is `lead` either way.
                let lead = DateChip.tagPad + DateChip.faviconSize + DateChip.iconGap + 2
                let h = DateChip.height + 4
                let left = x + lead / 2 - lead + 2, right = end + DateChip.tagPad / 2
                return (chip, CGRect(x: left, y: centerY - h / 2, width: right - left, height: h))
            }
            return (chip, CGRect(x: x, y: centerY - DateChip.height / 2, width: chip.width, height: DateChip.height))
        }
    }

    /// An X post's byline, inside its card.
    private var bylineFrame: CGRect? {
        guard byline != nil, let line = textLineFragments.first else { return nil }
        let left = (card?.inset ?? 0) + Tokens.space4
        return CGRect(x: columnLeft + left, y: line.typographicBounds.maxY - XByline.height,
                      width: textWidth - left - Tokens.space4, height: XByline.height)
    }

    /// X's logo on that byline, the button that opens the post.
    var logoButton: CGRect? { bylineFrame.flatMap { byline?.logoButton(in: $0) } }

    /// The fold chevron, just after the last word and level with its letters.
    var foldFrame: CGRect? {
        guard fold != nil, let line = ownLines.last else { return nil }
        return CGRect(x: line.lastWordEnd + (page?.unnamedWidth ?? 0) + Tokens.space2, y: line.lettersMidY - Self.arrow / 2, width: Self.arrow, height: Self.arrow)
    }

    /// The folded heading's key when `point` is on its chevron (a 44pt target).
    func foldKey(at point: CGPoint) -> String? {
        guard let fold, let frame = foldFrame, frame.insetBy(dx: -10, dy: -10).contains(point) else { return nil }
        return fold.key
    }

    /// The card's frame from this fragment's top-left, at the text column; a
    /// page's is around its title.
    var blockFrame: CGRect? {
        if let page, let first = textLineFragments.first, let last = ownLines.last {
            return page.frame(top: first.typographicBounds.minY, bottom: last.typographicBounds.maxY, left: columnLeft, width: textWidth)
        }
        return block.map { CGRect(x: columnLeft, y: Tokens.space1, width: $0.size.width, height: $0.size.height) }
    }

    /// What a tap on the card under `point` (in this fragment's own coordinates) does.
    func blockTap(at point: CGPoint) -> EmbedBlock.Tap? {
        guard let card: any DrawnCard = page ?? block, let frame = blockFrame, frame.contains(point) else { return nil }
        return card.tap
    }

    /// The link card's frame in this fragment's own coordinates.
    var linkCardFrame: CGRect? {
        linkCard.map { $0.frame.offsetBy(dx: 0, dy: linkCardDrop) }
    }

    /// The middle of the marker of a bullet whose link draws as a card, from
    /// this fragment's top: beside the card's first line.
    var cardMarkerY: CGFloat? {
        marker == nil ? nil : linkCardFrame.map { $0.minY + (Tokens.leadingRelaxed * Tokens.bodySize) / 2 }
    }

    /// The page of the link card under `point` (in this fragment's own coordinates).
    func linkCardURL(at point: CGPoint) -> String? {
        guard let linkCard, linkCard.frame.offsetBy(dx: 0, dy: linkCardDrop).contains(point) else { return nil }
        return linkCard.url
    }

    /// How far the link card sits below the fragment's top: it rides just
    /// above its line, so when the line is pushed down (by the fields under
    /// the title) the card moves with it instead of drawing over them.
    private var linkCardDrop: CGFloat {
        guard let linkCard, let line = textLineFragments.first else { return 0 }
        return max(0, line.typographicBounds.minY - (linkCard.size.height + Tokens.space1 + Tokens.space2))
    }

    /// A `---` line's hairline, across the text column (Tauri's `hr`): on
    /// whole pixels, so it is as crisp wherever the page has scrolled to.
    var dividerFrame: CGRect? {
        guard divider, let line = textLineFragments.first else { return nil }
        let scale = host?.window?.screen.scale ?? host?.traitCollection.displayScale ?? 3
        let top = ((layoutFragmentFrame.minY + line.typographicBounds.midY) * scale).rounded() / scale - layoutFragmentFrame.minY
        return CGRect(x: columnLeft, y: top, width: textWidth, height: 1)
    }

    /// Where a table row's wrapped cells start: at the text column, their
    /// foot on the row's folded line.
    var cellsOrigin: CGPoint? {
        guard let cells = card?.cells, let line = textLineFragments.first else { return nil }
        return CGPoint(x: columnLeft, y: line.typographicBounds.minY - cells.height)
    }

    /// A table row's slice of the grid, without the room above and below the table.
    var gridFrame: CGRect? {
        guard let card, card.grid else { return nil }
        let top = card.first ? Tokens.space2 : 0
        return CGRect(x: columnLeft, y: top, width: textWidth, height: cardHeight(card) - top - (card.last ? Tokens.space2 : 0))
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        if let dividerFrame {
            context.setFillColor(Tokens.rule.resolvedColor(with: host?.traitCollection ?? .current).cgColor)
            context.fill(dividerFrame.offsetBy(dx: point.x, dy: point.y))
        }
        if let page, let frame = blockFrame?.offsetBy(dx: point.x, dy: point.y), let line = textLineFragments.first {
            let traits = host?.traitCollection ?? UITraitCollection.current
            UIGraphicsPushContext(context)
            page.draw(in: frame, middle: point.y + line.lettersMidY, traits: traits)
            UIGraphicsPopContext()
        }
        if let card {
            UIGraphicsPushContext(context)
            if card.scroll != nil {
                // The words and lines of a table wider than the page are laid over the text.
                let lent = card.cells?.lent(to: self) ?? []
                MainActor.assumeIsolated { (host as? NoteTextView)?.wideTables?.stage.redraw(card.cells ?? card, lent: lent) }
            } else {
                drawCard(card, at: point)
                if let cells = card.cells, let origin = cellsOrigin {
                    cells.draw(at: CGPoint(x: point.x + origin.x, y: point.y + origin.y), lent: cells.lent(to: self), host: host, in: context)
                }
            }
            UIGraphicsPopContext()
        }
        if chips != nil {
            let traits = host?.traitCollection ?? UITraitCollection.current
            UIGraphicsPushContext(context)
            for (chip, rect) in chipFrames where chip.tone == .tag || chip.tone == .mention {
                let pill = rect.offsetBy(dx: point.x, dy: point.y)
                chip.fill.resolvedColor(with: traits).setFill()
                UIBezierPath(roundedRect: pill, cornerRadius: chip.tone == .mention ? pill.height / 2 : DateChip.radius).fill()
                guard chip.tone == .mention else { continue }
                let tile = CGRect(x: pill.minX + 4, y: pill.midY - DateChip.faviconSize / 2, width: DateChip.faviconSize, height: DateChip.faviconSize)
                let shape = UIBezierPath(roundedRect: tile, cornerRadius: 5)
                if let source = chip.favicon, let icon = (host as? NoteTextView)?.images?.image(source, filling: CGSize(width: DateChip.faviconSize, height: DateChip.faviconSize)) {
                    UIGraphicsGetCurrentContext()?.saveGState()
                    shape.addClip()
                    icon.draw(in: tile)
                    UIGraphicsGetCurrentContext()?.restoreGState()
                } else {
                    // Until the site's icon arrives: its first letter on a quiet tile.
                    Tokens.surface.resolvedColor(with: traits).setFill()
                    shape.fill()
                    let mark = NSAttributedString(string: chip.letter, attributes: [.font: Tokens.inter(11, .semibold), .foregroundColor: Tokens.textSecondary.resolvedColor(with: traits)])
                    let size = mark.size()
                    mark.draw(at: CGPoint(x: tile.midX - size.width / 2, y: tile.midY - size.height / 2))
                }
            }
            UIGraphicsPopContext()
        }
        super.draw(at: point, in: context)
        if let titleIcon, let line = textLineFragments.first {
            UIGraphicsPushContext(context)
            let bounds = line.typographicBounds
            let size = titleIcon.glyphSize
            NSAttributedString(string: titleIcon.glyph, attributes: [.font: UIFont.systemFont(ofSize: titleIcon.size * 0.85)])
                // The first-line indent is the icon's room: it draws just before the text.
                .draw(at: CGPoint(x: point.x + columnLeft, y: point.y + bounds.midY - size.height / 2))
            UIGraphicsPopContext()
        }
        if let byline, let bylineFrame {
            UIGraphicsPushContext(context)
            byline.draw(in: bylineFrame.offsetBy(dx: point.x, dy: point.y), showsLogo: (host as? NoteTextView)?.isUserInteractionEnabled == true,
                        images: (host as? NoteTextView)?.images, traits: host?.traitCollection ?? UITraitCollection.current)
            UIGraphicsPopContext()
        }
        if let fold, let frame = foldFrame {
            UIGraphicsPushContext(context)
            let traits = host?.traitCollection ?? UITraitCollection.current
            // Just turned, it swings from where it was.
            let left = turnAge.map { 1 - min(1, $0 / Tokens.durationBase) } ?? 0
            context.saveGState()
            context.translateBy(x: point.x + frame.midX, y: point.y + frame.midY)
            context.rotate(by: (fold.folded ? 1 : -1) * left * left * .pi / 2)
            UIImage.kore(fold.folded ? "ChevronRight" : "ChevronDown", size: 16)?
                .withTintColor((page == nil ? Tokens.textMuted : Tokens.textSecondary).resolvedColor(with: traits), renderingMode: .alwaysOriginal)
                .draw(in: CGRect(x: -8, y: -8, width: 16, height: 16))
            context.restoreGState()
            UIGraphicsPopContext()
        }
        if images != nil {
            UIGraphicsPushContext(context)
            drawImages(at: point)
            UIGraphicsPopContext()
        }
        if let linkCard {
            UIGraphicsPushContext(context)
            linkCard.draw(at: CGPoint(x: point.x, y: point.y + linkCardDrop), images: (host as? NoteTextView)?.images, traits: host?.traitCollection ?? UITraitCollection.current)
            UIGraphicsPopContext()
        }
        if let block, let frame = blockFrame {
            UIGraphicsPushContext(context)
            block.draw(at: CGPoint(x: frame.minX + point.x, y: frame.minY + point.y), images: (host as? NoteTextView)?.images, traits: host?.traitCollection ?? UITraitCollection.current)
            UIGraphicsPopContext()
        }
        if chips != nil {
            // Tauri's date chip: 6pt corners, a neutral fill.
            let traits = host?.traitCollection ?? UITraitCollection.current
            UIGraphicsPushContext(context)
            for (chip, rect) in chipFrames where chip.tone != .tag && chip.tone != .mention {
                let frame = rect.offsetBy(dx: point.x, dy: point.y)
                chip.fill.resolvedColor(with: traits).setFill()
                UIBezierPath(roundedRect: frame, cornerRadius: DateChip.radius).fill()
                let ink = chip.ink.resolvedColor(with: traits)
                let text = NSAttributedString(string: chip.label, attributes: [.font: DateChip.font, .foregroundColor: ink])
                let size = text.size()
                var x = frame.midX - size.width / 2
                if let icon = chip.icon, let image = UIImage.kore(icon, size: DateChip.iconSize) {
                    x = frame.minX + Tokens.space2
                    image.withTintColor(ink, renderingMode: .alwaysOriginal).draw(in: CGRect(x: x, y: frame.midY - DateChip.iconSize / 2, width: DateChip.iconSize, height: DateChip.iconSize))
                    x += DateChip.iconSize + DateChip.iconGap
                }
                text.draw(at: CGPoint(x: x, y: frame.midY - size.height / 2))
            }
            UIGraphicsPopContext()
        }
        guard let marker, let mark = markerFrame?.offsetBy(dx: point.x, dy: point.y) else { return }
        let traits = host?.traitCollection ?? UITraitCollection.current
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        switch marker.kind {
        case .task(let state):
            let age = turnAge
            let size = Self.box * TaskTick.scale(age)
            let frame = mark.insetBy(dx: (Self.box - size) / 2, dy: (Self.box - size) / 2)
            switch state {
            case .done:
                // Tauri's ticked box: a filled accent circle with a check, the text muted, no strike.
                context.setFillColor(Tokens.accentFill.resolvedColor(with: traits).withAlphaComponent(0.6).cgColor)
                context.fillEllipse(in: frame)
                let check = size * 0.62, line = TaskTick.line(check)
                context.addPath(TaskTick().path(in: CGRect(x: frame.midX - check / 2, y: frame.midY - check / 2, width: check, height: check))
                    .trimmedPath(from: 0, to: TaskTick.drawn(age)).cgPath)
                context.setStrokeColor(Tokens.textOnAccent.resolvedColor(with: traits).cgColor)
                context.setLineWidth(line.lineWidth)
                context.setLineCap(line.lineCap)
                context.setLineJoin(line.lineJoin)
                context.strokePath()
            case .todo:
                UIImage.kore("Circle", size: Self.box)?
                    .withTintColor(Tokens.textMuted.resolvedColor(with: traits), renderingMode: .alwaysOriginal)
                    .draw(in: frame)
            default:
                // In progress, dropped, deferred: drawn the same on the Mac.
                TaskGlyph.draw(state, in: frame, accent: Tokens.accent.resolvedColor(with: traits).cgColor,
                               muted: Tokens.textMuted.resolvedColor(with: traits).cgColor,
                               warning: Tokens.warning.resolvedColor(with: traits).cgColor, context: context)
                drawPill(state, at: point, traits: traits)
            }
        case .bullet:
            // Folded, the themed accent dot on a soft ring (meowdown's collapsed item).
            if marker.folded {
                context.setFillColor(Tokens.accent.resolvedColor(with: traits).withAlphaComponent(0.16).cgColor)
                context.fillEllipse(in: mark.insetBy(dx: -5, dy: -5))
            }
            context.setFillColor((marker.folded ? Tokens.accent : Tokens.textMuted).resolvedColor(with: traits).cgColor)
            context.fillEllipse(in: mark)
        }
    }

    /// The dot or box a list line starts with, in this fragment's coordinates.
    var markerFrame: CGRect? {
        guard let marker, let line = textLineFragments.first else { return nil }
        let baseline = line.typographicBounds.minY + line.glyphOrigin.y
        let centerY = cardMarkerY ?? baseline - marker.font.xHeight / 2
        // From the paragraph's indent, not the glyphs: an empty item's
        // collapsed marker would otherwise shift its dot off the column.
        let indent = (textElement as? NSTextParagraph)?.attributedString.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        // A box starts at its column's edge, right under the words above it;
        // a dot (Tauri's 5px) a hair in, where a round thing looks flush with letters.
        let isDot = marker.kind == .bullet, size = isDot ? ListColumns.dotSize : Self.box
        return CGRect(x: columnLeft + (indent?.firstLineHeadIndent ?? 0) - marker.room + (isDot ? ListColumns.dotInset : 0), y: centerY - size / 2, width: size, height: size)
    }

    /// What an open task's box alone can't say (`in progress`, `deferred`),
    /// as a small pill after its last word, when the line has room for it.
    private func drawPill(_ state: NoteMarks.TaskState, at point: CGPoint, traits: UITraitCollection) {
        guard let words = state.pill, let line = ownLines.last, line.characterRange.length > 0,
              let string = (textElement as? NSTextParagraph)?.attributedString.string as NSString? else { return }
        // The paragraph's newline ends the line: the pill follows the last word.
        var last = line.characterRange.upperBound
        if last - 1 < string.length, string.character(at: last - 1) == 10 { last -= 1 }
        let end = line.locationForCharacter(at: last)
        let label = NSAttributedString(string: words, attributes: [.font: Tokens.inter(12, .medium),
                                                                   .foregroundColor: Tokens.textMuted.resolvedColor(with: traits)])
        let size = label.size()
        let x = line.typographicBounds.minX + end.x + Tokens.space2
        let width = size.width + Tokens.space2 * 2
        guard x + width <= columnLeft + textWidth else { return }
        let height = size.height + 2
        let centerY = line.typographicBounds.minY + line.glyphOrigin.y - Tokens.prose(Tokens.bodySize).xHeight / 2
        let box = CGRect(x: point.x + x, y: point.y + centerY - height / 2, width: width, height: height)
        Tokens.surfaceActive.resolvedColor(with: traits).setFill()
        UIBezierPath(roundedRect: box, cornerRadius: height / 2).fill()
        label.draw(at: CGPoint(x: box.minX + Tokens.space2, y: box.minY + 1))
    }

    /// `top` laid over the opaque `base`, as one solid colour.
    static func over(_ top: UIColor, _ base: UIColor) -> UIColor {
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (br, bg, bb, ba): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        top.getRed(&r, green: &g, blue: &b, alpha: &a)
        base.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        return UIColor(red: r * a + br * (1 - a), green: g * a + bg * (1 - a), blue: b * a + bb * (1 - a), alpha: 1)
    }

    /// This line's slice of a soft card (an X post, a table, a callout):
    /// rounded at its first and last line, one surface tone up from the
    /// page, or a wash of a callout's ink with its icon on the first line.
    /// How far down this paragraph's slice of `card` reaches.
    func cardHeight(_ card: CardPart) -> CGFloat {
        // The note's last paragraph carries the page's empty end in its
        // frame, or no room at all after it with no final newline: a card
        // ends its padding under its last line either way.
        guard card.last, let line = ownLines.last else { return layoutFragmentFrame.height }
        if card.grid { return line.typographicBounds.maxY + Tokens.space3 + Tokens.space2 }
        return line.typographicBounds.maxY + (card.tone == nil ? Tokens.space4 : MarkdownStyler.blockMargin)
    }

    private func drawCard(_ card: CardPart, at point: CGPoint) {
        let traits = host?.traitCollection ?? UITraitCollection.current
        // From the text column's left edge, whatever this fragment's own indent.
        let height = cardHeight(card)
        // Each slice's edges on whole pixels, opaque and a point over the next
        // slice: no hairline between lines, wherever the page has scrolled to.
        let scale = host?.window?.screen.scale ?? host?.traitCollection.displayScale ?? 3
        let snap = { (y: CGFloat) in (y * scale).rounded() / scale }
        let top = snap(layoutFragmentFrame.minY) - layoutFragmentFrame.minY
        let bottom = snap(layoutFragmentFrame.minY + height) - layoutFragmentFrame.minY
        let margin = card.first ? card.marginAbove : 0
        let overlap = card.last ? 0 : 1
        let rect = CGRect(x: point.x + columnLeft + card.inset, y: point.y + top + margin, width: textWidth - card.inset, height: bottom - top - margin + CGFloat(overlap))
        if card.grid {
            let inner = CGRect(x: rect.minX, y: rect.minY + (card.first ? Tokens.space2 : 0), width: rect.width,
                               height: rect.height - (card.first ? Tokens.space2 : 0) - (card.last ? Tokens.space2 : 0))
            guard inner.height > 1, let context = UIGraphicsGetCurrentContext() else { return }
            TableGrid(slice: inner, columns: card.columns, isFirst: card.first, isLast: card.last, radius: Tokens.radiusMd)
                .draw(ink: Tokens.border.resolvedColor(with: traits).cgColor, band: Tokens.surfaceHover.resolvedColor(with: traits).cgColor, in: context)
            return
        }
        let tone = card.tone?.resolvedColor(with: traits)
        // A callout is Tauri's (#980): a 9% wash of its ink, radius-md on
        // every corner and no bar; its icon and title carry the kind. Other
        // cards are one surface step up, rounded at radius-xl.
        var corners: UIRectCorner = []
        if card.first { corners.formUnion([.topLeft, .topRight]) }
        if card.last { corners.formUnion([.bottomLeft, .bottomRight]) }
        let radius = tone == nil ? Tokens.radiusXl : Tokens.radiusMd
        let wash = tone?.withAlphaComponent(0.09) ?? Tokens.surfaceHover.resolvedColor(with: traits)
        Self.over(wash, Tokens.surfaceApp.resolvedColor(with: traits)).setFill()
        UIBezierPath(roundedRect: rect, byRoundingCorners: corners, cornerRadii: CGSize(width: radius, height: radius)).fill()
        guard let tone, card.icon != nil || card.label != nil, let line = textLineFragments.first else { return }
        let bounds = line.typographicBounds
        let baseline = point.y + bounds.minY + line.glyphOrigin.y
        let size = MarkdownStyler.calloutIconSize
        let x = point.x + columnLeft + Tokens.space4
        if let name = card.icon {
            let centerY = baseline - Tokens.inter(Tokens.bodySize).capHeight / 2
            UIImage.kore(name, size: size)?.withTintColor(tone, renderingMode: .alwaysOriginal)
                .draw(in: CGRect(x: x, y: centerY - size / 2, width: size, height: size))
        }
        if let label = card.label {
            let font = Tokens.inter(Tokens.bodySize, .semibold)
            NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: tone])
                .draw(at: CGPoint(x: x + size + Tokens.space2, y: baseline - font.ascender))
        }
    }

    /// Each picture on a rounded card; a quiet card while its pixels decode.
    private func drawImages(at point: CGPoint) {
        let store = (host as? NoteTextView)?.images
        let traits = host?.traitCollection ?? UITraitCollection.current
        for (source, rect, round, reserved) in imageFrames {
            let frame = rect.offsetBy(dx: point.x, dy: point.y)
            let card = round ? UIBezierPath(ovalIn: frame) : UIBezierPath(roundedRect: frame, cornerRadius: min(Tokens.radiusXl, frame.height / 4))
            if let image = store?.image(source, filling: reserved) {
                UIGraphicsGetCurrentContext()?.saveGState()
                if self.card?.dimmed == true { UIGraphicsGetCurrentContext()?.setAlpha(0.45) }
                card.addClip()
                // Filled, not squeezed: a face cropped to its tile.
                let scale = max(frame.width / image.size.width, frame.height / image.size.height)
                let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                image.draw(in: CGRect(x: frame.midX - drawn.width / 2, y: frame.midY - drawn.height / 2, width: drawn.width, height: drawn.height))
                UIGraphicsGetCurrentContext()?.restoreGState()
            } else {
                Tokens.surfaceActive.resolvedColor(with: traits).setFill()
                card.fill()
            }
        }
    }
}
