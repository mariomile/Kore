import AppKit
import UniformTypeIdentifiers

/// Hands TextKit 2 a `MacMarkerFragment` for every list line whose marker is hidden.
final class MacEditorLayout: NSObject, NSTextLayoutManagerDelegate {
    weak var host: NSTextView?

    func textLayoutManager(_ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: NSTextLocation, in textElement: NSTextElement) -> NSTextLayoutFragment {
        // Never for a table's cell, set away from the page (`TableCells`).
        if textLayoutManager === host?.textLayoutManager, location.compare(textLayoutManager.documentRange.location) == .orderedSame {
            // The first line was styled again: its room may have come or gone.
            let room = (textElement as? NSTextParagraph)?.attributedString.openingRoom ?? 0
            DispatchQueue.main.async { [weak host] in (host as? MacNoteTextView)?.openingRoomSoon(room) }
        }
        if let paragraph = textElement as? NSTextParagraph, paragraph.attributedString.length > 0 {
            let string = paragraph.attributedString
            if let url = string.attribute(.macCard, at: 0, effectiveRange: nil) as? String {
                let card = MacLinkCardFragment(textElement: textElement, range: textElement.elementRange)
                card.url = url
                card.picture = string.attribute(.macCardPicture, at: 0, effectiveRange: nil) as? MacCardPicture
                return card
            }
            if let post = string.attribute(.macPost, at: 0, effectiveRange: nil) as? MacPostEmbed {
                let fragment = MacPostFragment(textElement: textElement, range: textElement.elementRange)
                fragment.embed = post
                return fragment
            }
            if let card = string.attribute(.macPage, at: 0, effectiveRange: nil) as? MacPageCard {
                let page = MacPageFragment(textElement: textElement, range: textElement.elementRange)
                page.card = card
                page.host = host
                return page
            }
            if string.attribute(.macRule, at: 0, effectiveRange: nil) != nil {
                let rule = MacRuleFragment(textElement: textElement, range: textElement.elementRange)
                rule.host = host
                return rule
            }
            var folded = false
            string.enumerateAttribute(.macFolded, in: NSRange(location: 0, length: string.length)) { value, _, stop in
                if value != nil { folded = true; stop.pointee = true }
            }
            if folded { return MacFoldedFragment(textElement: textElement, range: textElement.elementRange) }
            if let embed = string.attribute(.macImage, at: 0, effectiveRange: nil) as? MacImageEmbed {
                let image = MacImageFragment(textElement: textElement, range: textElement.elementRange)
                image.embed = embed
                image.host = host
                return image
            }
            if string.attribute(.macEmbed, at: 0, effectiveRange: nil) != nil {
                // A lazy styling pass may have added a card after the last scroll.
                DispatchQueue.main.async { [weak host] in (host as? MacNoteTextView)?.placeEmbedsSoon(updateTitle: false) }
            }
            let marker = string.attribute(.macMarker, at: 0, effectiveRange: nil) as? MacListMarker
            var chips = string.attribute(.macBlock, at: 0, effectiveRange: nil) != nil
                || string.attribute(.macTable, at: 0, effectiveRange: nil) != nil
            string.enumerateAttribute(.macChip, in: NSRange(location: 0, length: string.length)) { value, _, stop in
                if value != nil { chips = true; stop.pointee = true }
            }
            guard marker != nil || chips else { return NSTextLayoutFragment(textElement: textElement, range: textElement.elementRange) }
            let fragment = MacMarkerFragment(textElement: textElement, range: textElement.elementRange)
            fragment.marker = marker
            fragment.padding = host?.textContainer?.lineFragmentPadding ?? 0
            fragment.host = host
            return fragment
        }
        return NSTextLayoutFragment(textElement: textElement, range: textElement.elementRange)
    }
}

extension NSTextLayoutFragment {
    /// The paragraph's offset in the note.
    var paragraphStart: Int? {
        guard let content = textLayoutManager?.textContentManager else { return nil }
        return content.offset(from: content.documentRange.location, to: rangeInElement.location)
    }

    /// The room above a note's first line that TextKit drops, for what draws
    /// in it (a picture, a card's edge, a table's header); 0 on any other
    /// line. The text starts that much lower on the page (`layoutColumn`).
    var openingRoom: CGFloat {
        guard let start = textLayoutManager?.documentRange.location, rangeInElement.location.compare(start) == .orderedSame,
              let string = (textElement as? NSTextParagraph)?.attributedString else { return 0 }
        return string.openingRoom
    }

    /// The fragment's frame with the room it draws in above it.
    var drawnFrame: CGRect {
        let frame = layoutFragmentFrame, room = openingRoom
        return CGRect(x: frame.minX, y: frame.minY - room, width: frame.width, height: frame.height + room)
    }
}

extension NSAttributedString {
    /// The room its first line draws in above its letters: the space before
    /// the paragraph, and the line spacing TextKit keeps above any line but
    /// a text's first.
    var openingRoom: CGFloat {
        guard length > 0, let style = attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle else { return 0 }
        let drawn: [NSAttributedString.Key] = [.macBlock, .macTable, .macImage]
        return drawn.contains { attribute($0, at: 0, effectiveRange: nil) != nil } ? style.paragraphSpacingBefore + style.lineSpacing : 0
    }
}

/// A list line that draws its bullet dot or round checkbox in the gutter,
/// centred on the first line's capitals: Kore's markers, not characters.
final class MacMarkerFragment: NSTextLayoutFragment, MacImageWaiter {
    var marker: MacListMarker?
    var padding: CGFloat = 0
    weak var host: NSView?
    static let box: CGFloat = 16

    override var renderingSurfaceBounds: CGRect {
        let drawn = drawnFrame
        return super.renderingSurfaceBounds
            .union(CGRect(x: -40, y: -4, width: 80, height: layoutFragmentFrame.height + 8))
            .union(CGRect(x: -drawn.minX, y: layoutFragmentFrame.height - drawn.height, width: columnWidth, height: drawn.height))
    }

    /// A byline's face arrived: draw again.
    @MainActor func thumbnailReady() {
        guard let host, let manager = textLayoutManager,
              manager.textLayoutFragment(for: rangeInElement.location) === self else { return }
        let origin = (host as? NSTextView)?.textContainerOrigin ?? .zero
        host.setNeedsDisplay(layoutFragmentFrame.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -layoutFragmentFrame.minX - 1, dy: -1))
    }

    /// The text column's width (the container's), for blocks that span it.
    private var columnWidth: CGFloat {
        (host as? NSTextView)?.textContainer?.size.width ?? layoutFragmentFrame.width
    }

    /// The marker's frame in this fragment's coordinates.
    var markerFrame: CGRect? {
        guard let marker, let line = textLineFragments.first else { return nil }
        let bounds = line.typographicBounds
        let cap = MacTokens.inter(MacMarkdownStyler.bodySize).capHeight
        let centerY = bounds.minY + (marker.top ?? line.glyphOrigin.y - cap / 2)
        let x = -layoutFragmentFrame.minX + padding + marker.center
        let size: CGFloat = marker.kind == .bullet ? 5 : Self.box
        return CGRect(x: x - size / 2, y: centerY - size / 2, width: size, height: size)
    }

    /// An open task's state the box alone can't say ("in progress",
    /// "deferred"), as a small muted pill after its last word.
    private func drawPill(for kind: ListItem.Kind, at point: CGPoint, in context: CGContext) {
        guard let words = kind.task?.pill, let line = ownLines.last, line.characterRange.length > 0 else { return }
        var end = line.locationForCharacter(at: line.characterRange.upperBound)
        // The paragraph's newline ends the line: the pill follows the last word.
        if let string = (textElement as? NSTextParagraph)?.attributedString.string as NSString?,
           line.characterRange.upperBound - 1 < string.length,
           string.character(at: line.characterRange.upperBound - 1) == 10 {
            end = line.locationForCharacter(at: line.characterRange.upperBound - 1)
        }
        var fill = NSColor.gray, ink = NSColor.gray
        (host?.effectiveAppearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            fill = MacTokens.ns(.surfaceActive).usingColorSpace(.sRGB) ?? fill
            ink = MacTokens.ns(.textMuted).usingColorSpace(.sRGB) ?? ink
        }
        let label = NSAttributedString(string: words, attributes: [.font: MacTokens.inter(MacTokens.textXs - 1), .foregroundColor: ink])
        let size = label.size()
        let x = line.typographicBounds.minX + end.x + MacTokens.space2
        guard x + size.width + MacTokens.space2 * 2 <= columnWidth - layoutFragmentFrame.minX else { return }
        let height = size.height + 2
        let centerY = line.typographicBounds.minY + line.glyphOrigin.y - MacTokens.inter(MacMarkdownStyler.bodySize).capHeight / 2
        let box = CGRect(x: point.x + x, y: point.y + centerY - height / 2, width: size.width + MacTokens.space2 * 2, height: height)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.current = previous }
        fill.setFill()
        NSBezierPath(roundedRect: box, xRadius: height / 2, yRadius: height / 2).fill()
        label.draw(at: CGPoint(x: box.minX + MacTokens.space2, y: box.minY + 1))
    }

    /// Tags' and dates' pills, behind their text, one per line they sit on.
    private func drawChips(at point: CGPoint, in context: CGContext) {
        guard let string = (textElement as? NSTextParagraph)?.attributedString else { return }
        var fills: [MacChip: CGColor] = [:]
        var ink = NSColor.labelColor
        (host?.effectiveAppearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            fills[.accent] = MacTokens.ns(.accentSoft).cgColor
            fills[.neutral] = MacTokens.chipNS.cgColor
            fills[.mention] = MacTokens.ns(.surfaceActive).cgColor
            ink = MacTokens.ns(.text)
        }
        let font = MacTokens.inter(MacMarkdownStyler.bodySize)
        string.enumerateAttribute(.macChip, in: NSRange(location: 0, length: string.length)) { value, range, _ in
            guard let raw = value as? Int, let chip = MacChip(rawValue: raw), let fill = fills[chip] else { return }
            if chip == .mention, let mention = string.attribute(.macMention, at: range.location, effectiveRange: nil) as? MacMention {
                drawMention(mention, range, fill: fill, at: point, in: context)
                return
            }
            let chipFont = string.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont ?? font
            let label = (string.attribute(.macChipLabel, at: range.location, effectiveRange: nil) as? String).map {
                NSAttributedString(string: $0, attributes: [.font: chipFont, .foregroundColor: ink])
            }
            for line in textLineFragments {
                let span = NSIntersectionRange(line.characterRange, range)
                guard span.length > 0 else { continue }
                let left = line.typographicBounds.minX
                let x0 = left + line.locationForCharacter(at: span.location).x - MacChip.padding
                // A label's pill takes the label's own width: after a wide kern,
                // TextKit places the next character short of where it draws.
                let width = label.map { $0.size().width + 2 * MacChip.padding }
                    ?? left + line.locationForCharacter(at: NSMaxRange(span)).x - x0
                let baseline = line.typographicBounds.minY + line.glyphOrigin.y
                let rect = CGRect(x: point.x + x0, y: point.y + baseline - font.ascender - 1,
                                  width: width, height: font.ascender - font.descender + 2)
                context.setFillColor(fill)
                context.addPath(CGPath(roundedRect: rect, cornerWidth: MacChip.radius, cornerHeight: MacChip.radius, transform: nil))
                context.fillPath()
                if let label {
                    let origin = CGPoint(x: point.x + x0 + MacChip.padding, y: point.y + baseline - chipFont.ascender)
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                    label.draw(at: origin)
                    NSGraphicsContext.restoreGraphicsState()
                }
            }
        }
    }

    /// A table's header row on the surface tone, a rounded band across the
    /// column; body rows draw nothing (space keeps them apart, no grid).
    private func drawTable(_ row: MacTableRow, at point: CGPoint, in context: CGContext) {
        guard row.first else { return }
        var tone = NSColor.gray.cgColor
        (host?.effectiveAppearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            tone = MacTokens.ns(.surfaceHover).cgColor
        }
        let frame = layoutFragmentFrame
        let top = point.y - openingRoom + MacTokens.space2
        let bottom = point.y + frame.height - (row.last ? MacTokens.space2 : 0)
        guard bottom - top > 1 else { return }
        let band = CGRect(x: point.x - frame.minX + padding, y: top, width: columnWidth - 2 * padding, height: bottom - top)
        context.saveGState()
        context.setFillColor(tone)
        context.addPath(CGPath(roundedRect: band, cornerWidth: MacTokens.radiusMd, cornerHeight: MacTokens.radiusMd, transform: nil))
        context.fillPath()
        context.restoreGState()
    }

    /// The table row this line is, when its words wrap inside their columns.
    var cells: TableCells? {
        guard let string = (textElement as? NSTextParagraph)?.attributedString, string.length > 0 else { return nil }
        return (string.attribute(.macTable, at: 0, effectiveRange: nil) as? MacTableRow)?.cells
    }

    /// Where those cells start: at the text column, their foot on the row's folded line.
    var cellsOrigin: CGPoint? {
        guard let cells, let line = textLineFragments.first else { return nil }
        return CGPoint(x: padding - layoutFragmentFrame.minX, y: line.typographicBounds.minY - cells.height)
    }

    /// A callout line's slice of its tinted block, and the title's icon.
    private func drawBlock(at point: CGPoint, in context: CGContext) {
        guard let string = (textElement as? NSTextParagraph)?.attributedString, string.length > 0 else { return }
        if let row = string.attribute(.macTable, at: 0, effectiveRange: nil) as? MacTableRow {
            drawTable(row, at: point, in: context)
            if let cells = row.cells, let origin = cellsOrigin {
                cells.draw(at: CGPoint(x: point.x + origin.x, y: point.y + origin.y), lent: cells.lent(to: self), host: host as? NSTextView, in: context)
            }
            return
        }
        guard let block = string.attribute(.macBlock, at: 0, effectiveRange: nil) as? MacBlock else { return }
        let appearance = host?.effectiveAppearance ?? NSAppearance.currentDrawing()
        var tint = NSColor.gray
        appearance.performAsCurrentDrawingAppearance { tint = MacTokens.calloutNS(block.kind).usingColorSpace(.sRGB) ?? .gray }
        block.fill(fragment: self, at: point, column: columnWidth, in: context, appearance: appearance)
        let left = point.x - layoutFragmentFrame.minX
        if let byline = block.byline {
            let top = block.first ? MacBlock.outer + MacBlock.postPad : 0
            byline.draw(in: CGRect(x: left + block.inset + MacBlock.padding, y: point.y - openingRoom + top,
                                   width: columnWidth - block.inset - 2 * MacBlock.padding, height: MacXByline.height),
                        context: context, appearance: appearance, waiting: self,
                        hovered: paragraphStart.map { $0 == (host as? MacNoteTextView)?.hoveredPost } ?? false, isEditing: block.isEditing)
            return
        }
        guard block.kind != MacBlock.post else { return }
        guard block.first, block.kind != MacBlock.code, let line = textLineFragments.first, let image = NSImage(named: block.icon) else { return }
        let size: CGFloat = 16
        let cap = MacTokens.inter(MacMarkdownStyler.bodySize).capHeight
        let centerY = line.typographicBounds.minY + line.glyphOrigin.y - cap / 2
        let iconRect = CGRect(x: left + MacBlock.padding, y: point.y + centerY - size / 2, width: size, height: size)
        guard let mask = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        context.saveGState()
        // The view is flipped; a CGImage mask draws upright only unflipped.
        context.translateBy(x: iconRect.minX, y: iconRect.maxY)
        context.scaleBy(x: 1, y: -1)
        let local = CGRect(origin: .zero, size: iconRect.size)
        context.clip(to: local, mask: mask)
        context.setFillColor(tint.cgColor)
        context.fill(local)
        context.restoreGState()
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        drawBlock(at: point, in: context)
        drawChips(at: point, in: context)
        super.draw(at: point, in: context)
        guard let marker, let frame = markerFrame?.offsetBy(dx: point.x, dy: point.y) else { return }
        var ink = NSColor.gray.cgColor, accent = ink, onAccent = ink, muted = ink, full = ink, warning = ink
        (host?.effectiveAppearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            ink = MacTokens.ns(.textSecondary).cgColor
            accent = MacTokens.ns(.accentFill).withAlphaComponent(0.55).cgColor
            onAccent = MacTokens.ns(.textOnAccent).cgColor
            muted = MacTokens.ns(.textMuted).cgColor
            full = MacTokens.ns(.accent).cgColor
            warning = NSColor(MacTokens.warning).cgColor
        }
        drawPill(for: marker.kind, at: point, in: context)
        context.saveGState()
        switch marker.kind {
        case .bullet where marker.folded:
            // Folded shut: an accent dot in a soft accent halo (Meowdown's collapsed bullet).
            var dot = ink, halo = ink
            (host?.effectiveAppearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
                dot = MacTokens.ns(.accentFill).cgColor
                halo = MacTokens.ns(.accentFill).withAlphaComponent(0.35).cgColor
            }
            context.setFillColor(halo)
            context.fillEllipse(in: frame.insetBy(dx: -3, dy: -3))
            context.setFillColor(dot)
            context.fillEllipse(in: frame)
        case .bullet:
            context.setFillColor(ink)
            context.fillEllipse(in: frame)
        case .task(.todo):
            context.setStrokeColor(muted)
            context.setLineWidth(1.5)
            context.strokeEllipse(in: frame.insetBy(dx: 0.75, dy: 0.75))
        case .task(.done):
            context.setFillColor(accent)
            context.fillEllipse(in: frame)
            context.setStrokeColor(onAccent)
            context.setLineWidth(1.6)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            // The view is flipped: y grows down.
            context.move(to: CGPoint(x: frame.minX + frame.width * 0.28, y: frame.minY + frame.height * 0.52))
            context.addLine(to: CGPoint(x: frame.minX + frame.width * 0.44, y: frame.minY + frame.height * 0.68))
            context.addLine(to: CGPoint(x: frame.minX + frame.width * 0.73, y: frame.minY + frame.height * 0.36))
            context.strokePath()
        case .task(let state):
            // In progress, dropped, deferred: drawn the same on the iPhone.
            TaskGlyph.draw(state, in: frame, accent: full, muted: muted, warning: warning, context: context)
        case .ordered:
            break
        }
        context.restoreGState()
    }
}

/// The note's text view: TextKit 2, the Kore reading column centred in the
/// page, clicks on links and checkboxes, Kore's Markdown shortcuts.
final class MacNoteTextView: NSTextView {
    /// The laid-out frame of the line starting at `range`, in this view.
    func firstRectForLine(_ range: NSRange) -> NSRect? {
        guard let layout = textLayoutManager, let content = layout.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: range.location) else { return nil }
        layout.ensureLayout(for: NSTextRange(location: start))
        guard let fragment = layout.textLayoutFragment(for: start) else { return nil }
        return fragment.drawnFrame.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    var onLink: ((String) -> Void)?
    /// Kore's caret bar over AppKit's (SmoothCaret.swift).
    var smoothCaret: MacSmoothCaret?
    var onToggleTask: ((Int) -> Void)?
    /// ⌘⇧J: the AI menu on the selection.
    var onAIMenu: (() -> Void)?
    /// ⌘K with text selected: link it to a note or a web address. Returns
    /// false with nothing selected, so ⌘K keeps its usual meaning.
    var onLinkMenu: (() -> Bool)?
    /// The header (title, properties) drawn above the text, inside the scroll.
    var header: NSView? {
        didSet { oldValue?.removeFromSuperview(); if let header { addSubview(header) }; layoutColumn() }
    }
    /// The footer (incoming backlinks) drawn under the text, inside the scroll.
    var footer: NSView? {
        didSet { oldValue?.removeFromSuperview(); if let footer { addSubview(footer) }; layoutColumn() }
    }
    /// The note's properties, laid between its title heading and its body.
    var titleAccessory: NSView? {
        didSet { oldValue?.removeFromSuperview(); if let titleAccessory { addSubview(titleAccessory) }; placeEmbedsSoon() }
    }
    /// A block zoom's breadcrumb: while set it takes the header's place, and
    /// the header and the properties step aside (block-zoom.css).
    var zoomBar: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let zoomBar { addSubview(zoomBar) }
            header?.isHidden = zoomBar != nil
            layoutColumn()
        }
    }
    /// The room the title heading should keep under it for the accessory.
    var onTitleGap: ((CGFloat) -> Void)?
    private var titleGapAsked: CGFloat = 0
    /// Told when the text starts or stops opening with a `# ` title: the
    /// properties go under it, or in the header without one.
    var onTitle: ((Bool) -> Void)?
    private var opensWithTitle: Bool?
    /// Where the properties stand in the text: under the title's own lines.
    private var titlePanel: TitlePanel?

    private struct TitlePanel: Equatable {
        let top, height: CGFloat
        var bottom: CGFloat { top + height }
    }
    /// What sits above the text: the header, and the room the first line draws in.
    private var headerHeight: CGFloat = MacTokens.space6
    private var openingRoom: CGFloat = 0

    /// The first line was laid out again: the text moves when its room did.
    func openingRoomSoon(_ room: CGFloat) {
        if abs(room - openingRoom) > 0.5 { layoutColumnSoon() }
    }

    /// The fragment `local` (a point in the text) is on, the first line's
    /// for a point in the room above it.
    func fragment(at local: CGPoint) -> NSTextLayoutFragment? {
        let inRoom = local.y < 0 && local.y >= -openingRoom
        return textLayoutManager?.textLayoutFragment(for: inRoom ? CGPoint(x: local.x, y: 0) : local)
    }

    /// Where the page's first line begins, its room included.
    var textTop: CGFloat { textContainerOrigin.y - openingRoom }
    private var footerHeight: CGFloat = MacTokens.space6

    // MARK: Folds (PageFold.swift)

    /// How the page stood when a section on it began to fold, until it lands.
    var foldStart: PageFoldStart?
    let foldMotion = FoldMotion()
    /// How far past the window's foot the text is laid out and drawn while a
    /// section that opened pushes its lines out there.
    var foldReach: CGFloat = 0

    override func viewportBounds(for controller: NSTextViewportLayoutController) -> CGRect {
        var bounds = super.viewportBounds(for: controller)
        bounds.size.height += foldReach
        return bounds
    }
    /// What the header and the properties take over the text.
    var roomOverText: CGFloat { headerHeight + titleGapAsked }
    /// Room kept under the footer after a section folds while the page shows
    /// its end: the line that was clicked stays under the pointer instead of
    /// the page dropping onto its shorter end. Scrolling up gives it back.
    private var footerHold: CGFloat = 0

    /// The hold for a page whose content ends at `end`.
    private func hold(past end: CGFloat) -> CGFloat {
        guard !embedded, let scroll = enclosingScrollView else { return 0 }
        let top = foldStart.map(scrollAfter) ?? scroll.contentView.bounds.minY
        guard top > 0.5 else { return 0 }
        let room = max(0, top + scroll.contentView.bounds.height - end)
        return foldStart == nil ? min(footerHold, room) : room
    }

    private func releaseHold() {
        guard footerHold > 0, foldStart == nil, let shown = enclosingScrollView?.contentView.bounds,
              shown.minY <= 0.5 || shown.maxY <= bounds.height - footerHold else { return }
        layoutColumn()
    }

    /// The view is as tall as its column, from the header to under the
    /// backlinks, whatever height AppKit asks for: AppKit goes by TextKit's
    /// height of the text, a line off after some edits, and the page ended
    /// over its last lines or long after them. AppKit asks after most keys:
    /// one that moved nothing costs no column.
    override func setFrameSize(_ newSize: NSSize) {
        var size = newSize
        if isPage {
            let textHeight = laidOutTextHeight()
            size.height = columnHeight(over: textHeight)
            guard size != frame.size || hasMoved(textHeight) else { return }
        }
        fittedHeight = size.height
        layingOut { super.setFrameSize(size) }
        layoutColumn()
    }

    override func sizeToFit() {
        guard isPage else { return super.sizeToFit() }
        setFrameSize(frame.size)
    }

    /// The text starts under the header; the inset's height is split so the
    /// view's height (text + 2 × inset) leaves room for header and footer.
    /// One row of a longer page: showing the caret scrolls that page.
    var embedded = false
    /// The text took the keys.
    var onFocus: () -> Void = {}

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus() }
        followCaretSoon()
        return took
    }

    override func scrollRangeToVisible(_ range: NSRange) {
        guard embedded else { return super.scrollRangeToVisible(range) }
        guard let rect = glyphRect(for: range) ?? firstRectForLine(range),
              let outer = enclosingScrollView?.superview else { return }
        _ = outer.scrollToVisible(convert(rect.insetBy(dx: 0, dy: -MacTokens.space6), to: outer))
    }

    /// The SwiftUI pieces laid over the text (header, properties, footer,
    /// cards) take their own clicks first. TextKit 2 adds its fragment views
    /// after them, above them in the subview order, and those would hand the
    /// click to the text instead (a property field that never takes focus).
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        for view in overlays where !view.isHidden && view.frame.contains(local) {
            if let hit = view.hitTest(local) { return hit }
        }
        return super.hitTest(point)
    }

    /// The pieces over the text (header, footer, cards) are its children for
    /// VoiceOver and UI tests too: a text view names only its text otherwise.
    override func accessibilityChildren() -> [Any]? {
        for kept in [bylineElements, pictureElements, boxElements, pageElements] { kept.startOver() }
        let drawn: [Any] = postBylines() + drawnPictures() + drawnTaskBoxes() + drawnPages()
        let handle: [Any] = grip.superview === self && !grip.isHidden ? [grip] : []
        return (super.accessibilityChildren() ?? []) + overlays.filter { !$0.isHidden } + handle + drawn
    }
    let bylineElements = DrawnElements(), pictureElements = DrawnElements(), boxElements = DrawnElements(), pageElements = DrawnElements()

    /// Each X post, named for VoiceOver by its byline ("X post by …"), which
    /// is drawn, not text: the text view alone would read its Markdown. Its
    /// frame is the card, as the pointer finds it: the byline's own line is
    /// hidden text, a point wide.
    private func postBylines() -> [NSAccessibilityElement] {
        guard let storage = textStorage, let manager = textLayoutManager, let content = manager.textContentManager,
              let window else { return [] }
        var found: [NSAccessibilityElement] = []
        storage.enumerateAttribute(.macBlock, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let byline = (value as? MacBlock)?.byline,
                  let location = content.location(content.documentRange.location, offsetBy: range.location),
                  let fragment = manager.textLayoutFragment(for: location) else { return }
            let card = PostBlock.at(range.location, in: storage.string as NSString).flatMap { self.postCard($0) }
            let rect = card ?? fragment.drawnFrame.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
            let element = self.bylineElements.next { MacPostBylineElement() }
            element.post = byline.post
            element.setAccessibilityRole(.button)
            element.setAccessibilityLabel("X post by \(byline.name) \(byline.handle)")
            element.setAccessibilityFrame(window.convertToScreen(convert(rect, to: nil)))
            element.setAccessibilityParent(self)
            element.setAccessibilityValue(selectedRange().length > 0 && selectedPost?.range.location == range.location ? "selected" : "")
            element.setAccessibilityIdentifier("editor.xpost")
            found.append(element)
        }
        return found
    }

    private var overlays: [NSView] {
        var views: [NSView] = [titleAccessory, zoomBar, header, footer].compactMap { $0 }
        views += postWords?.views ?? []
        views += embedViews.values.sorted { $0.frame.minY < $1.frame.minY }
        return views + agentViews
    }
    /// What agents wrote or show here, laid over the text (MacAgentMarks).
    var agentViews: [NSView] = []
    /// Told once the text is laid out and its cards are placed.
    var onPlaced: (() -> Void)?

    // MARK: Pointer

    /// Whether the pointer is on the text itself: not on a piece laid over it
    /// (header, properties, cards) nor on anything above the editor in the
    /// window, such as the Settings card or a dialog. AppKit hands the text
    /// view its cursor and hover events by area, whatever covers it, so the
    /// I-beam and the block grip leaked through Settings.
    private func ownsPointer(_ event: NSEvent) -> Bool {
        guard let content = window?.contentView else { return true }
        guard pointerLandsHere(event) else { return false }
        let point = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        guard let hit = content.hitTest(point) else { return false }
        return !overlays.contains { hit === $0 || hit.isDescendant(of: $0) }
    }

    private var pointerOwned = false

    /// No area-wide cursor rects: the cursor follows the pointer test above.
    override func resetCursorRects() {}

    override func cursorUpdate(with event: NSEvent) { updatePointer(event) }

    /// The text's own cursor (I-beam, or a link's hand) while the pointer is
    /// on the text; the arrow once when it leaves for something laid over it,
    /// which then sets its own.
    @discardableResult
    private func updatePointer(_ event: NSEvent) -> Bool {
        let owned = ownsPointer(event)
        defer { pointerOwned = owned }
        if owned {
            let point = convert(event.locationInWindow, from: nil)
            // A saved post opens on a click: the pointing hand, as on a link.
            // So do a page's card, a tag, a drawn checkbox and a bullet that folds: they act on a click.
            let acts = post(at: point) != nil || pageCard(at: point) != nil || attribute(.macTag, at: point) != nil || taskBox(at: point) != nil || bulletDot(at: point, foldable: true) != nil
            (acts ? .pointingHand : (attribute(.cursor, at: point) as? NSCursor) ?? .iBeam).set()
        } else if pointerOwned {
            NSCursor.arrow.set()
        }
        return owned
    }

    // MARK: Embeds

    /// Makes the card a fence or a `![[Note]]` line stands for, with what it can do to its source.
    var makeEmbed: ((MacEmbedBlock, EmbedActions) -> NSView)?
    private var embedViews: [EmbedPlace: NSView] = [:]
    private var placing = false
    private var needsTitlePlacement = false
    private var scrollWatch: NSObjectProtocol?
    private(set) var undoWatch: UndoWatch?

    override func viewDidHide() {
        super.viewDidHide()
        (textStorage?.delegate as? MacMarkdownStyler)?.tailPaused = true
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        guard window != nil, !isHiddenOrHasHiddenAncestor else { return }
        (textStorage?.delegate as? MacMarkdownStyler)?.tailPaused = false
        layoutColumn()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        followCaretSoon()
        (textStorage?.delegate as? MacMarkdownStyler)?.tailPaused = window == nil || isHiddenOrHasHiddenAncestor
        if let scrollWatch { NotificationCenter.default.removeObserver(scrollWatch); self.scrollWatch = nil }
        if undoWatch == nil { undoWatch = UndoWatch(self) }
        guard window != nil, let clip = enclosingScrollView?.contentView else { return }
        PageFold.add(self)
        watchTextHeight()
        if columnStale { layoutColumn() }
        clip.postsBoundsChangedNotifications = true
        placeEmbedsSoon()
        // TextKit lays the text out as it scrolls into view: the cards follow.
        scrollWatch = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.placeEmbedsSoon(updateTitle: false)
                self?.readingSoon()
                self?.releaseHold()
                self?.releasePlace()
            }
        }
        readingSoon()
    }

    /// Told where the note is being read as it scrolls (the outline's section).
    var onReadingOffset: ((Int) -> Void)?
    private var readingPending = false
    private var lastReading: Int?

    /// Once a frame at most: the character at the view's top third.
    private func readingSoon() {
        guard onReadingOffset != nil, !embedded, !readingPending else { return }
        readingPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.readingPending = false
            let visible = self.visibleRect
            guard visible.height > 0 else { return }
            let offset = self.characterIndexForInsertion(at: NSPoint(x: visible.midX, y: visible.minY + visible.height / 3))
            guard offset != self.lastReading else { return }
            self.lastReading = offset
            self.onReadingOffset?(offset)
        }
    }

    /// Places the cards once the edit or caret move in progress is laid out.
    func placeEmbedsSoon(updateTitle: Bool = true) {
        if updateTitle { needsTitlePlacement = true }
        guard !placing, !isHiddenOrHasHiddenAncestor else { return }
        placing = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.placing = false
            guard self.window != nil, !self.isHiddenOrHasHiddenAncestor else { return }
            self.placeEmbeds()
            self.onPlaced?()
        }
    }

    /// Places the properties and the cards in this same turn.
    func placeEmbedsNow() {
        needsTitlePlacement = true
        placeEmbeds()
    }

    /// TextKit's viewport includes its overdraw. A daily stream row instead
    /// lays out its entire text, with scrolling handled by the outer stream.
    var embedRange: NSRange? {
        guard let storage = textStorage, let manager = textLayoutManager, let content = manager.textContentManager else { return nil }
        if embedded { return NSRange(location: 0, length: storage.length) }
        guard let viewport = manager.textViewportLayoutController.viewportRange else { return nil }
        let start = content.offset(from: content.documentRange.location, to: viewport.location)
        let end = content.offset(from: content.documentRange.location, to: viewport.endLocation)
        guard start >= 0, start <= end, end <= storage.length else { return nil }
        return NSRange(location: start, length: end - start)
    }

    /// One card on the page. The styler gives one block to every line that
    /// embeds the same thing (`![[Plan]]` twice), so a card is its block and
    /// which of those lines, top down, it stands on.
    private struct EmbedPlace: Hashable {
        let block: MacEmbedBlock
        let nth: Int
    }

    /// The cards' lines on screen, with where each starts.
    private func embedPlaces() -> [(place: EmbedPlace, start: Int)] {
        guard let storage = textStorage, let viewport = embedRange else { return [] }
        let text = storage.string as NSString
        var found: [(place: EmbedPlace, start: Int)] = []
        var seen: [MacEmbedBlock: Int] = [:]
        storage.enumerateAttribute(.macEmbed, in: viewport) { value, range, _ in
            guard let block = value as? MacEmbedBlock else { return }
            // Two such lines in a row are one run of the attribute.
            var start = range.location
            while start < NSMaxRange(range) {
                found.append((EmbedPlace(block: block, nth: seen[block, default: 0]), start))
                seen[block, default: 0] += 1
                start = NSMaxRange(text.paragraphRange(for: NSRange(location: start, length: 0)))
            }
        }
        return found
    }

    /// Lays each card over the line its source keeps for it.
    private func placeEmbeds() {
        guard let storage = textStorage, let manager = textLayoutManager, let content = manager.textContentManager else { return }
        placeLeafHint()
        let padding = textContainer?.lineFragmentPadding ?? 0
        let width = max(0, (textContainer?.size.width ?? bounds.width) - 2 * padding)
        if needsTitlePlacement {
            needsTitlePlacement = false
            placeTitleAccessory()
        }
        if !cardedBlocks.isEmpty { placeBlockCards() }
        placePostRing()
        postWords?.place()
        guard embedRange != nil else { return }
        let places = embedPlaces()
        if let first = places.first, let last = places.last {
            layOut(through: NSRange(location: first.start, length: last.start - first.start + 1))
        }
        for (place, start) in places {
            guard let location = content.location(content.documentRange.location, offsetBy: start) else { continue }
            guard let fragment = manager.textLayoutFragment(for: location) else { continue }
            let block = place.block
            let lineTop = fragment.textLineFragments.first?.typographicBounds.minY ?? 0
            guard let card = embedView(at: place) else { continue }
            // A line under the caret shows as typed: its card sits under it.
            let first = fragment.textLineFragments.first?.typographicBounds
            let under = block.isLine && (first?.height ?? block.height) < block.height - 1
            let top = under ? (fragment.ownLines.last?.typographicBounds.maxY ?? 0) + MacTokens.space2 : lineTop
            let frame = NSRect(x: textContainerOrigin.x + padding + block.indent, y: textContainerOrigin.y + fragment.layoutFragmentFrame.minY + top,
                               width: max(0, width - block.indent), height: block.height)
            if card.frame != frame { card.frame = frame }
            if card.isHidden { card.isHidden = false }
        }
        let shown = Set(places.map(\.place))
        lazy var inNote = embedsInNote()
        for (place, view) in embedViews where !shown.contains(place) {
            // A kept card scrolled away holds on to what it has, out of sight.
            if (view as? MacKeptCard)?.isKept == true, inNote.contains(place.block) {
                if !view.isHidden { view.isHidden = true }
                continue
            }
            view.removeFromSuperview()
            embedViews[place] = nil
        }
    }

    /// The first card of `block`, made the first time it is asked for.
    func embedView(for block: MacEmbedBlock) -> NSView? { embedView(at: EmbedPlace(block: block, nth: 0)) }

    private func embedView(at place: EmbedPlace) -> NSView? {
        if let made = embedViews[place] { return made }
        let actions = EmbedActions(
            edit: { [weak self] in self?.editEmbed(place) },
            change: { [weak self] next in self?.rewriteEmbed(place, with: next) },
            remove: { [weak self] in self?.rewriteEmbed(place, with: nil) })
        guard let made = makeEmbed?(place.block, actions) else { return nil }
        addSubview(made)
        embedViews[place] = made
        return made
    }

    private func embedsInNote() -> Set<MacEmbedBlock> {
        guard let storage = textStorage else { return [] }
        var found = Set<MacEmbedBlock>()
        storage.enumerateAttribute(.macEmbed, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            if let block = value as? MacEmbedBlock { found.insert(block) }
        }
        return found
    }

    /// Where the lines of the first card that `matches` start, anywhere in the note.
    func start(where matches: (MacEmbedBlock) -> Bool) -> (block: MacEmbedBlock, at: Int)? {
        guard let storage = textStorage else { return nil }
        var found: (MacEmbedBlock, Int)?
        storage.enumerateAttribute(.macEmbed, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
            guard let block = value as? MacEmbedBlock, matches(block) else { return }
            found = (block, range.location)
            stop.pointee = true
        }
        return found
    }

    /// Measures the properties under the title heading, asks the title for
    /// exactly their height (plus a gap) of room, and lays the page out again
    /// when they moved or changed height.
    private func placeTitleAccessory() {
        guard let accessory = titleAccessory, let storage = textStorage else { return }
        let title = MacMarkdownStyler.titleLine(storage.string as NSString)
        if opensWithTitle != (title != nil) {
            opensWithTitle = title != nil
            onTitle?(title != nil)
        }
        let height = zoomBar == nil && title != nil ? accessory.fittingSize.height : 0
        accessory.isHidden = height < 1
        let gap = height < 1 ? 0 : height + MacTokens.space4
        if gap != titleGapAsked {
            titleGapAsked = gap
            onTitleGap?(gap)
        }
        let end = height < 1 ? nil : title.flatMap { wordsEnd(ofLineAt: $0.location) }
        let panel = end.map { TitlePanel(top: $0 + MacTokens.space4, height: height) }
        guard panel != titlePanel else { return }
        titlePanel = panel
        layoutColumn()
    }

    /// Where the words of the line at `location` end, in the text.
    private func wordsEnd(ofLineAt location: Int) -> CGFloat? {
        guard let manager = textLayoutManager, let content = manager.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: location) else { return nil }
        // From the top: a line keeps its old place until those above it are laid out.
        let end = content.location(start, offsetBy: 1) ?? start
        if let above = NSTextRange(location: content.documentRange.location, end: end) { manager.ensureLayout(for: above) }
        guard let fragment = manager.textLayoutFragment(for: start) else { return nil }
        return fragment.layoutFragmentFrame.minY + (fragment.ownLines.last?.typographicBounds.maxY ?? 0)
    }

    /// Where the line of the web video playing under `point` starts.
    func videoLine(at point: NSPoint) -> Int? {
        embedPlaces().first { place, _ in
            guard place.block.video != nil, let card = embedViews[place] else { return false }
            return !card.isHidden && card.frame.contains(point)
        }?.start
    }

    /// Where a card's line starts: on screen, or further off for a kept card
    /// scrolled away.
    private func start(of place: EmbedPlace) -> Int? {
        embedPlaces().first { $0.place == place }?.start ?? start(where: { $0 === place.block })?.at
    }

    /// The whole source a card stands for: a fence's opener to its closing
    /// line, or its one line.
    private func fenceRange(of place: EmbedPlace) -> NSRange? {
        guard let start = start(of: place) else { return nil }
        let text = string as NSString
        var line = text.paragraphRange(for: NSRange(location: start, length: 0))
        if place.block.isLine { return line }
        while NSMaxRange(line) < text.length {
            line = text.paragraphRange(for: NSRange(location: NSMaxRange(line), length: 0))
            let raw = text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.hasPrefix("```") || raw.hasPrefix("~~~") { return NSRange(location: start, length: NSMaxRange(line) - start) }
        }
        return nil
    }

    /// The card's change written into its fence as one undoable edit (nil
    /// takes the fence out of the note: "Remove view from note").
    private func rewriteEmbed(_ place: EmbedPlace, with next: String?) {
        guard let range = fenceRange(of: place), let storage = textStorage else { return }
        let old = (string as NSString).substring(with: range)
        let ending = old.hasSuffix("\n") ? "\n" : ""
        let new = next.map { $0 + ending } ?? ""
        guard new != old, shouldChangeText(in: range, replacementString: new) else { return }
        storage.replaceCharacters(in: range, with: new)
        didChangeText()
        placeEmbedsSoon()
    }

    /// Puts the caret on the fence's first field, which shows it as typed.
    private func editEmbed(_ place: EmbedPlace) {
        guard let start = start(of: place) else { return }
        let text = string as NSString
        let opener = text.paragraphRange(for: NSRange(location: start, length: 0))
        // A fence's caret goes inside it, on the line after its opener; a
        // line's own to its end.
        let at = place.block.isLine ? NSMaxRange(MacMarkdownStyler.trimmingNewline(opener, text)) : NSMaxRange(opener)
        window?.makeFirstResponder(self)
        setSelectedRange(NSRange(location: min(at, text.length), length: 0))
    }

    override var textContainerOrigin: NSPoint {
        NSPoint(x: textContainerInset.width, y: headerHeight)
    }

    /// Centres a `readingWidth` column, with at least `space8` either side.
    /// The text column's width, each time the column is laid out.
    var onColumnWidth: ((CGFloat) -> Void)?

    /// The least height the view takes: the page it sits in.
    private var floorHeight: CGFloat { max(minSize.height, enclosingScrollView?.contentSize.height ?? 0) }

    /// In a scroll view and laid out there: its height is its column's.
    /// Before that, or on its own in a window, AppKit sizes it.
    private var isPage: Bool { !columnStale && isVerticallyResizable && enclosingScrollView != nil }

    /// The header, the text and the footer, or the page when that is taller.
    private func columnHeight(over text: CGFloat) -> CGFloat { max(floorHeight, headerHeight + text + footerHeight) }

    /// Longer than any text that fits a page: TextKit's height can read short
    /// for a moment in a long note, which is never laid out whole for it.
    private static let pageLength = 8_000
    /// Characters under the screen that are laid out to find the text's end.
    private static let nearEnd = 1_000

    /// Where the text ends, the empty line after a final newline included.
    /// Never read off the view, which AppKit may resize long after the text
    /// moved. Read off the lines themselves wherever the end is on the page
    /// or near it, laid out first: TextKit keeps the old places of the lines
    /// under an edit until then, and can go on giving a height the text no
    /// longer has. Further up a long note, that height is the best there is,
    /// but for the screen: the text goes on under it, whatever TextKit, which
    /// counts from nothing once the lines wrap again, has laid out so far.
    private func laidOutTextHeight() -> CGFloat {
        guard let manager = textLayoutManager else { return 0 }
        let used = manager.usageBoundsForTextContainer.maxY, document = manager.documentRange
        let isShort = used <= floorHeight && (textStorage?.length ?? 0) <= Self.pageLength
        let near = manager.textViewportLayoutController.viewportRange.flatMap { shown in
            manager.offset(from: shown.endLocation, to: document.endLocation) <= Self.nearEnd ? NSTextRange(location: shown.location, end: document.endLocation) : nil
        }
        guard let lines = isShort ? document : near else {
            if let end = lastEnd, abs(end.used - used) < 0.5 { return end.height }
            guard !embedded, let shown = enclosingScrollView?.contentView.bounds else { return used }
            return max(used, shown.maxY - textContainerOrigin.y)
        }
        manager.ensureLayout(for: lines)
        let lineHeight = styler?.lineHeight ?? 0
        var end: CGFloat?
        manager.enumerateTextLayoutFragments(from: lines.location, options: [.ensuresLayout, .ensuresExtraLineFragment]) { fragment in
            let frame = fragment.layoutFragmentFrame
            let words = fragment.textLineFragments.last?.typographicBounds.maxY ?? 0
            let bottom = fragment.emptyLastLine(height: lineHeight)?.maxY ?? max(frame.height, words)
            end = max(end ?? 0, frame.minY + bottom)
            return true
        }
        guard let height = end else { return used }
        lastEnd = (height, manager.usageBoundsForTextContainer.maxY)
        return height
    }

    /// The end last read off the lines, and TextKit's height then: it holds
    /// while that does, so the backlinks keep their place once the last line
    /// is scrolled away above them.
    private var lastEnd: (height: CGFloat, used: CGFloat)?
    /// The text's height the column was last laid out for.
    private var columnTextHeight: CGFloat = 0
    /// The height the view last took, or was asked to take, for its column.
    private var fittedHeight: CGFloat = 0
    private var usage: NSKeyValueObservation?
    private var usedHeight: CGFloat = 0

    /// An undo, a line styled again or a title that made room moves the
    /// text's end with no key and no new size of the view: TextKit's own word
    /// of it asks for the column.
    private func watchTextHeight() {
        guard usage == nil else { return }
        usage = textLayoutManager?.observe(\.usageBoundsForTextContainer) { [weak self] manager, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let height = manager.usageBoundsForTextContainer.maxY
                guard abs(height - self.usedHeight) > 0.5 else { return }
                self.usedHeight = height
                self.followTextEndSoon()
            }
        }
    }

    /// A layout asked for while the page was hidden (a day stepped away
    /// from, a tab in the back) waits for the page to show again: skipping
    /// it for good left the footer where an earlier, empty layout put it.
    private var columnStale = true

    private var columnQueued = false

    /// The text's height may have moved (a fold, a new line): the footer is
    /// placed again once the text is laid out, so it never covers the lines
    /// that came back. In the next layout pass, so the text and what stands
    /// under it reach the screen in the same frame, or in the next turn for a
    /// window that lays nothing out.
    /// For a change that may leave the text's end where it was, use
    /// `followTextEndSoon`: a column measures the header and the backlinks.
    func layoutColumnSoon() {
        guard !columnQueued else { return }
        columnQueued = true
        needsLayout = true
        DispatchQueue.main.async { [weak self] in self?.layoutQueuedColumn() }
    }

    private func layoutQueuedColumn() {
        guard columnQueued else { return }
        columnQueued = false
        layoutColumn()
    }

    /// Each pass ends with the column under the text it just laid out: not
    /// every move of the last line is announced (the empty one takes the
    /// caret's height a pass later).
    override func layout() {
        layingOut { super.layout() }
        followTextEnd()
        keepPlace()
    }

    private var followQueued = false

    /// TextKit's height dips and comes back within most keys. The column is
    /// laid out again only when the text's end is somewhere else afterwards,
    /// at the same moment as `layoutColumnSoon`.
    private func followTextEndSoon() {
        guard !followQueued else { return }
        followQueued = true
        needsLayout = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.followQueued else { return }
            self.followTextEnd()
        }
    }

    private func followTextEnd() {
        followQueued = false
        if hasMoved(laidOutTextHeight()) { columnQueued = true }
        layoutQueuedColumn()
    }

    /// Whether the text ends elsewhere than the column was laid out for.
    private func hasMoved(_ textHeight: CGFloat) -> Bool { abs(textHeight - columnTextHeight) > 0.5 }

    override func didChangeText() {
        undoWatch?.told()
        super.didChangeText()
    }

    /// Gives the text the column's width, and nothing while that stays the
    /// same: left to follow the view, the text wrapped again at each step of a
    /// sidebar or a window's edge, for a column as wide as it was. When the
    /// lines do wrap again, the one being read is held (not in a very long note).
    private func wrap(to width: CGFloat) {
        guard width > 0, let container = textContainer else { return }
        container.widthTracksTextView = false
        guard abs(container.size.width - width) > 0.5 else { return }
        if heldPlace == nil { heldPlace = readingPlace }
        lastEnd = nil
        container.size = NSSize(width: width, height: container.size.height)
        // Now, before anything lays out the screen where the page stood.
        keepPlace()
    }

    /// The line being read, from the moment the lines wrap again until the
    /// page is scrolled, folded or written on (ReadingPlace.swift).
    var heldPlace: ReadingPlace?
    /// What scrolls the page now is its own layout, not the reader.
    private(set) var isLayingOut = false

    func layingOut(_ body: () -> Void) {
        let outer = isLayingOut
        isLayingOut = true
        body()
        isLayingOut = outer
    }

    func layoutColumn() {
        guard !isHiddenOrHasHiddenAncestor, window != nil else { columnStale = true; return }
        columnStale = false
        // Full width (Settings > Writing) stretches the text to a small edge margin.
        // Whole points: the rows over and under the text are sharp at 1x too.
        let room = max(0, bounds.width - 2 * MacTokens.space8)
        let width = MacAppearance.fullWidth ? room : min(room, MacTokens.readingWidth)
        let side = ((bounds.width - width) / 2).rounded()
        wrap(to: width)
        onColumnWidth?(width)
        let textHeight = laidOutTextHeight()
        columnTextHeight = textHeight
        headerHeight = (zoomBar ?? header).map { h -> CGFloat in
            h.frame = NSRect(x: side, y: MacTokens.space6, width: width, height: h.fittingSize.height)
            return h.frame.height + MacTokens.space6
        } ?? MacTokens.space6
        openingRoom = textStorage?.openingRoom ?? 0
        headerHeight += openingRoom
        // A title that is the note's last line keeps no room under it: TextKit
        // leaves out the last paragraph's spacing. The properties still take theirs.
        let overhang = max(0, (titlePanel?.bottom ?? 0) - textHeight)
        if let titlePanel {
            titleAccessory?.frame = NSRect(x: side, y: (headerHeight + titlePanel.top).rounded(), width: width, height: titlePanel.height)
        }
        footerHeight = footer.map { f -> CGFloat in
            let height = f.fittingSize.height
            // Hang the footer from the end of the text, never from the view's
            // bottom: opening it grows it downwards, and the view follows.
            f.frame = NSRect(x: side, y: (headerHeight + textHeight + overhang + MacTokens.space6).rounded(), width: width, height: height)
            return height + 2 * MacTokens.space6
        } ?? MacTokens.space6
        footerHeight += overhang
        footerHold = hold(past: headerHeight + textHeight + footerHeight)
        footerHeight += footerHold
        let inset = NSSize(width: side, height: (headerHeight + footerHeight) / 2)
        if textContainerInset != inset {
            textContainerInset = inset
            // The text's height moved: let the view resize, which places the
            // footer again. A short note keeps its page's height, so no
            // resize lays its lines out under a header that grew: ask for it.
            DispatchQueue.main.async { [weak self] in
                self?.sizeToFit()
                self?.textLayoutManager?.textViewportLayoutController.layoutViewport()
                // The caret stays where the line was until it is asked too.
                self?.updateInsertionPointStateAndRestartTimer(true)
                self?.followCaretSoon()
            }
        }
        // AppKit leaves the view at its old height when the text alone moved.
        let height = columnHeight(over: textHeight)
        if isPage, abs(height - fittedHeight) > 0.5 {
            fittedHeight = height
            DispatchQueue.main.async { [weak self] in self?.sizeToFit() }
        }
        keepPlace()
        placeEmbedsSoon()
    }

    // MARK: Hover (Tauri's wiki-link-hover-preview)

    /// What shows a card when the pointer rests on it.
    enum Hover: Equatable {
        case link(String), footnote(String)

        var key: NSAttributedString.Key {
            switch self {
            case .link: .macLink
            case .footnote: .macFootnote
            }
        }
    }

    /// A `[[link]]` or a footnote's number the pointer has rested on for a
    /// moment, with its glyphs' rect in this view. The card itself watches
    /// for the pointer leaving (LinkPeek).
    var onHover: ((Hover, NSRect) -> Void)?
    private var hovered: Hover?
    private var hoverTimer: Timer?
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        guard updatePointer(event) else {
            hideGrip()
            hoverPost(at: nil)
            endHover()
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        placeGrip(at: point)
        hoverPost(at: point)
        let target = (attribute(.macLink, at: point) as? String).map(Hover.link)
            ?? (attribute(.macFootnote, at: point) as? String).map(Hover.footnote)
        guard target != hovered else { return }
        endHover()
        guard let target else { return }
        hovered = target
        let rect = linkRect(at: point, target.key)
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.onHover?(target, rect) }
        }
    }

    private func endHover() {
        hoverTimer?.invalidate()
        hovered = nil
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hideGrip()
        hoverPost(at: nil)
        endHover()
    }

    /// Calls off the hover card due for the link under the pointer.
    func dropHoverCard() { hoverTimer?.invalidate() }

    /// The glyphs under `point` of its link (or of `key`'s run), in view coordinates.
    func linkRect(at point: NSPoint, _ key: NSAttributedString.Key = .macLink) -> NSRect {
        let index = characterIndexForInsertion(at: point)
        guard let storage = textStorage, storage.length > 0 else { return NSRect(origin: point, size: .zero) }
        var range = NSRange()
        let at = min(max(0, index), storage.length - 1)
        guard storage.attribute(key, at: at, longestEffectiveRange: &range, in: NSRange(location: 0, length: storage.length)) != nil
              || (at > 0 && storage.attribute(key, at: at - 1, longestEffectiveRange: &range, in: NSRange(location: 0, length: storage.length)) != nil)
        else { return NSRect(origin: point, size: .zero) }
        return glyphRect(for: range) ?? NSRect(origin: point, size: .zero)
    }

    /// The first line of `range` in view coordinates. `firstRect(forCharacterRange:)`
    /// ignores the header-shifted `textContainerOrigin`, so it lands above the text.
    func glyphRect(for range: NSRange) -> NSRect? {
        if let inCells = cellRect(for: range) { return inCells }
        guard let tlm = textLayoutManager, let content = tlm.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: range.location),
              let end = content.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end) else { return nil }
        var first: NSRect?
        tlm.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
            first = frame; return false
        }
        return first?.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    override func mouseDown(with event: NSEvent) {
        endHover()
        forceTaken = false
        pressedPost = nil
        let point = convert(event.locationInWindow, from: nil)
        // A click outside the words being edited closes them, and goes on.
        if closePostWords(pressedAt: point) { return }
        if let start = taskBox(at: point) { onToggleTask?(start); return }
        // A click on a bullet with lines under it folds them away or back (Tauri).
        if let start = bulletDot(at: point), !event.modifierFlags.contains(.command), onToggleBullet?(start) == true { return }
        if pressPost(event) { return }
        // A click selects a picture whole; a double click opens it large.
        if let hit = picture(at: point) {
            window?.makeFirstResponder(self)
            if event.clickCount >= 2 { onOpenPicture?(hit.source) } else { setSelectedRange(hit.range) }
            return
        }
        // A page's card opens when the press ends on it.
        if let start = pageCard(at: point)?.lineStart {
            window?.makeFirstResponder(self)
            pressedPage = start
            return
        }
        // A link opens when the press ends as a click: held harder, it peeks instead (`force`).
        if let target = attribute(.macLink, at: point) as? String, !event.modifierFlags.contains(.option) {
            pressedLink = target
            return
        }
        // So does a tag (TagClick.swift).
        if let tag = attribute(.macTag, at: point) as? String, !event.modifierFlags.contains(.option) {
            pressedTag = tag
            return
        }
        if let u = embeddedLink(at: point) ?? (attribute(.macURL, at: point) as? String).flatMap(URL.init(string:)) {
            openAddress(u, flip: event.modifierFlags.contains(.option))
            return
        }
        isPressing = true
        defer { isPressing = false }
        if pressInCells(event, at: point) { return }
        super.mouseDown(with: event)
    }

    /// AppKit follows a press on the text: the selection is the pointer's.
    private var isPressing = false

    /// Opens a web address (`flip`: the other way than Settings says); one of
    /// a video the note shows plays it from its moment.
    func openAddress(_ url: URL, flip: Bool) {
        if !flip, playMoment(url) { return }
        if let session = MacSession.current { session.openWeb(url, flip: flip) } else { NSWorkspace.shared.open(url) }
    }

    // MARK: Force click (MacNoteTextView+Force.swift)

    /// A force click on a `[[link]]`: its note in an editable peek, with the
    /// link's glyphs in this view.
    var onForceLink: ((String, NSRect) -> Void)?
    /// The link a press began on, opened on mouse up unless it was force-clicked.
    var pressedLink: String?
    /// The tag a press began on, and what a click on one does.
    var pressedTag: String?
    var onTag: ((String, NSPoint) -> Void)?
    /// This press already peeked or picked: the system's Look Up stays away.
    var forceTaken = false

    /// The page of the ` ```embed ` link card under `point`: its line's text
    /// is the hidden fence, so the whole card is the link.
    private func embeddedLink(at point: NSPoint) -> URL? {
        let local = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        guard let card = textLayoutManager?.textLayoutFragment(for: local) as? MacLinkCardFragment,
              (card.textElement as? NSTextParagraph)?.attributedString.string.hasPrefix("```") == true,
              card.cardRect.contains(local) else { return nil }
        return URL(string: card.url)
    }
    // MARK: Pages inside the note (MacPages.swift)

    /// The page whose card is held down (its line's start): it wears the
    /// pressed tone, and opens on mouse up.
    var pressedPage: Int? {
        didSet {
            guard oldValue != pressedPage else { return }
            redrawPage(at: oldValue)
            redrawPage(at: pressedPage)
        }
    }
    /// The words under a zoomed item with nothing in it.
    var leafHint: LeafHint?

    // MARK: Saved X posts (MacPostBlocks.swift, MacPostWords.swift)

    /// The press on a post, open until the button comes up.
    var pressedPost: PostPress?
    /// The post under the pointer, by its start.
    var hoveredPost: Int?
    /// The words of a post, open for editing on its card.
    var postWords: MacPostWords?
    private(set) lazy var postRing = PostRing(frame: .zero)

    /// The attribute under a point, only when the point is on its glyphs.
    func attribute(_ key: NSAttributedString.Key, at point: NSPoint) -> Any? {
        let index = characterIndexForInsertion(at: point)
        guard let storage = textStorage, storage.length > 0 else { return nil }
        for i in [index, index - 1] where i >= 0 && i < storage.length {
            if let value = storage.attribute(key, at: i, effectiveRange: nil) {
                let local = glyphRect(for: NSRange(location: i, length: 1)) ?? .zero
                if local.insetBy(dx: -2, dy: -2).contains(point) { return value }
            }
        }
        return nil
    }

    /// The task line start when `point` is on a drawn checkbox.
    private func taskBox(at point: NSPoint) -> Int? {
        guard let layout = textLayoutManager else { return nil }
        let container = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        guard let fragment = layout.textLayoutFragment(for: container) as? MacMarkerFragment,
              let frame = fragment.markerFrame, fragment.marker?.kind.task != nil else { return nil }
        let hit = frame.offsetBy(dx: fragment.layoutFragmentFrame.minX, dy: fragment.layoutFragmentFrame.minY).insetBy(dx: -6, dy: -6)
        guard hit.contains(container), let content = layout.textContentManager else { return nil }
        return content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
    }

    /// The line start of the bullet whose dot is under `point`.
    /// `foldable`: only a bullet with lines under it.
    private func bulletDot(at point: NSPoint, foldable: Bool = false) -> Int? {
        guard let layout = textLayoutManager else { return nil }
        let container = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        guard let fragment = layout.textLayoutFragment(for: container) as? MacMarkerFragment,
              let frame = fragment.markerFrame, fragment.marker?.kind == .bullet,
              !foldable || fragment.marker?.foldable == true else { return nil }
        let hit = frame.offsetBy(dx: fragment.layoutFragmentFrame.minX, dy: fragment.layoutFragmentFrame.minY).insetBy(dx: -8, dy: -8)
        guard hit.contains(container), let content = layout.textContentManager else { return nil }
        return content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
    }

    /// Folds or opens the bullet starting at a line (true when it had lines under it).
    var onToggleBullet: ((Int) -> Bool)?

    // MARK: Markdown keys

    /// Return continues a list (an empty item ends it), as Kore's editor.
    /// Whether an offset sits inside a ``` fence (the styler knows): text
    /// rules for lists and quotes stay out of code.
    var inFence: ((Int) -> Bool)?

    /// One typed replacement, the caret at `caret` after it.
    func type(_ string: String, in range: NSRange, caret: Int) {
        guard let storage = textStorage, shouldChangeText(in: range, replacementString: string) else { return }
        storage.replaceCharacters(in: range, with: string)
        didChangeText()
        setSelectedRange(NSRange(location: caret, length: 0))
    }

    /// A `PostBlock` or `BlockGaps` edit; one that only moves the caret writes nothing.
    func apply(_ edit: PostBlock.Edit) {
        if edit.range.length == 0, edit.text.isEmpty { return setSelectedRange(NSRange(location: edit.caret, length: 0)) }
        type(edit.text, in: edit.range, caret: edit.caret)
    }

    // MARK: Paste

    /// Saves a pasted file's bytes into the vault's attachments (data, file
    /// name, whether the name is the file's own or only `image.png` for a
    /// copied picture) and files its card when that kind is collected
    /// (PastedResources); its vault path, or nil when the write failed.
    var saveFile: ((Data, String, Bool) -> String?)?

    /// A web address pasted into the note, for its Links card.
    var onPastedLink: ((String) -> Void)?

    /// An X post's first line just written (its URL, the line, where): the
    /// editor reads the post and hands the whole card to `placePostCard`.
    var onPostCardHead: ((String, String, Int) -> Void)?

    /// Puts an X post's read card where its first line `head` stands
    /// (`XPostCard.place`), one undoable step; the caret keeps its place in
    /// the text around it. Nothing when the line was edited or removed meanwhile.
    func placePostCard(_ card: String, for head: String, near: Int) {
        guard let storage = textStorage, isEditable,
              let at = XPostCard.place(of: head, in: storage.string as NSString, near: near) else { return }
        // A head written in a nested bullet carries its indent: the card goes as deep.
        let indent = String(head.prefix { $0 == " " || $0 == "\t" })
        let landing = XPostCard.landing(XPostCard.indented(card, by: indent), over: at, caret: selectedRange())
        guard shouldChangeText(in: at, replacementString: landing.text) else { return }
        undoableTyping = nil
        storage.replaceCharacters(in: at, with: landing.text)
        didChangeText()
        setSelectedRange(landing.caret)
    }

    /// Pictures and web copies paste too, not only plain text.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        super.readablePasteboardTypes + [.png, .tiff, .html, .rtf, .fileURL, NSPasteboard.PasteboardType(RichText.markdownType)]
    }

    override func paste(_ sender: Any?) {
        if !pasteAsKore(NSPasteboard.general) { super.paste(sender) }
        session?.keepInPage()
    }

    /// A copy carries the Markdown (for Kore and Obsidian), HTML for Mail
    /// and Notes, and clean text for Messages, as the iPhone's does.
    override func copy(_ sender: Any?) {
        let selection = selectedRange()
        guard selection.length > 0, let storage = textStorage else { return super.copy(sender) }
        let text = storage.string as NSString
        let markdown = text.substring(with: selection)
        // Whole blocks copy without their line ids, a page with one of its own (Tauri).
        RichText.copy(session?.blockMode == true ? PageBlocks.copied(markdown, in: text) : markdown)
    }

    override func cut(_ sender: Any?) {
        let selection = selectedRange()
        guard selection.length > 0, isEditable else { return super.cut(sender) }
        // What is cut keeps its ids: links to it find it where it is pasted.
        RichText.copy((string as NSString).substring(with: selection))
        if !changeAtPost(selection, ""), !changeKeepingLines(selection, "") { type("", in: selection, caret: selection.location) }
    }

    /// Paste as Tauri pastes (the iPhone's NoteEditor.paste): a picture is
    /// saved to the vault's attachments and embedded; a web address over
    /// selected words links them, alone on an empty line it takes its
    /// site's look (Settings, Links); in code everything is plain text; a
    /// Kore or web copy arrives as its Markdown; more lines pasted into a
    /// list item stay in that item. False leaves the paste to AppKit.
    func pasteAsKore(_ board: NSPasteboard) -> Bool {
        guard let storage = textStorage, isEditable else { return false }
        undoableTyping = nil
        // Over a selected post a paste goes on a line under it.
        if closesPosts, board.pasteboardItems?.isEmpty == false, let post = selectedPost { writeUnder(post) }
        let selection = selectedRange()
        let text = storage.string as NSString
        let files = Self.files(on: board)
        if !files.isEmpty {
            // A picture shows; any other file is a link to it, as Kore's editor writes a pasted file.
            var links: [String] = []
            for pasted in files {
                guard let path = saveFile?(pasted.data, pasted.name, pasted.ownName) else { continue }
                let destination = path.replacingOccurrences(of: " ", with: "%20").replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
                let label = PastedResources.wikiLinkSafe(pasted.name).replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
                links.append(PastedResources.Kind.of(file: pasted.name) == .image ? "![](\(destination))" : "[\(label)](\(destination))")
            }
            guard !links.isEmpty else { NSSound.beep(); return true }
            let before = selection.location > 0 ? text.character(at: selection.location - 1) : 10
            let after = NSMaxRange(selection) < text.length ? text.character(at: NSMaxRange(selection)) : 10
            let embed = (before == 10 ? "" : "\n") + links.joined(separator: "\n") + (after == 10 ? "" : "\n")
            typePasted(embed, in: selection)
            return true
        }
        let plain = board.string(forType: .string)
        let address = plain?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isAddress = address?.range(of: #"^https?://\S+$"#, options: [.regularExpression, .caseInsensitive]) != nil
        if isAddress, let address { onPastedLink?(address) }
        if isAddress, let address {
            // A private note's addresses never reach the web, not even for a title.
            let web = !NoteText.isPrivate(storage.string)
            if selection.length == 0 {
                let line = text.paragraphRange(for: NSRange(location: min(selection.location, max(0, text.length - 1)), length: 0))
                if text.length == 0 || text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let spot = LinkSpot(url: address, title: nil, range: selection, look: .card, ownLine: true, marked: false)
                    let markdown = LinkLooks.markdown(spot, as: LinkLooks.defaultLook(for: address), title: web ? LinkPreviews.shared.preview(address)?.title : nil)
                    // A post's card brings the lines around it (XPostCard.landing).
                    let isPost = XPostCard.head(address) == markdown
                    if isPost || !changeKeepingLines(selection, markdown) {
                        type(markdown, in: selection, caret: selection.location + (markdown as NSString).length)
                    }
                    if web, isPost { onPostCardHead?(address, markdown, selection.location) }
                    return true
                }
                // In an empty bullet a post's card takes the bullet's place, as deep (iPhone's rule).
                var item = line
                while item.length > 0, text.character(at: NSMaxRange(item) - 1) == 10 { item.length -= 1 }
                if LinkLooks.defaultLook(for: address) == .preview, let head = XPostCard.head(address),
                   let indent = XPostCard.indent(ofEmptyBullet: text.substring(with: item)), inFence?(selection.location) != true {
                    let written = indent + head
                    type(written, in: item, caret: item.location + (written as NSString).length)
                    if web { onPostCardHead?(address, written, item.location) }
                    return true
                }
            } else {
                let words = text.substring(with: selection)
                if !words.contains("\n"), !words.contains("]") {
                    let link = "[\(words)](\(address))"
                    type(link, in: selection, caret: selection.location + (link as NSString).length)
                    return true
                }
            }
        }
        if inFence?(selection.location) == true {
            guard let plain else { return false }
            let nested = plain.replacingOccurrences(of: "\n", with: "\n" + shownLine(at: selection.location).nest)
            type(nested, in: selection, caret: selection.location + (nested as NSString).length)
            return true
        }
        // Kore's own copy (or Obsidian's) brings its Markdown; rich text
        // from Safari, Mail, Notes or Pages arrives as Markdown.
        let own = board.data(RichText.markdownType).map { String(decoding: $0, as: UTF8.self) }
        guard var pasted = own ?? RichText.markdown(from: board) ?? plain else { return false }
        // Lines pasted into a list item stay in it, under its text (Tauri:
        // `- a` + `x⏎y` is `- ax` and `  y`), never new items.
        let line = text.paragraphRange(for: NSRange(location: selection.location, length: 0))
        let raw = text.substring(with: MacMarkdownStyler.trimmingNewline(line, text))
        if pasted.contains("\n"), let item = ListItem.parse(raw) {
            let marker = (raw as NSString).substring(to: item.markerLength)
            let indent = String(marker.prefix { $0 == " " || $0 == "\t" })
            let hang = indent + String(repeating: " ", count: (marker as NSString).length - (indent as NSString).length)
            pasted = pasted.trimmingCharacters(in: .newlines).replacingOccurrences(of: "\n", with: "\n" + hang)
        }
        typePasted(pasted, in: selection)
        return true
    }

    /// Pasted lines at `selection`, the caret after them; a hidden `^id`
    /// stays on the line it names (`ZoomedItem.pasted`).
    private func typePasted(_ pasted: String, in selection: NSRange) {
        // Beside a post, the line break between them stays.
        if case .edit(let edit) = PostBlock.change(selection, typing: pasted, caret: selection, in: string as NSString) {
            return type(edit.text, in: edit.range, caret: edit.caret)
        }
        // On an empty line, as typed words: the lines around stay put.
        if changeKeepingLines(selection, pasted) { return }
        if let edit = ZoomedItem.pasted(pasted, over: selection, in: string as NSString) {
            type(edit.replacement, in: edit.range, caret: edit.caret)
        } else {
            type(pasted, in: selection, caret: selection.location + (pasted as NSString).length)
        }
    }

    /// The files on a pasteboard: those copied or dragged from Finder (any
    /// kind, not their icons) under their own names, or a copied picture as
    /// `image.png`.
    private static func files(on board: NSPasteboard) -> [(data: Data, name: String, ownName: Bool)] {
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return urls.compactMap { url in
                guard !url.hasDirectoryPath, let data = try? Data(contentsOf: url) else { return nil }
                return (data, url.lastPathComponent, true)
            }
        }
        // Text with a picture beside it (a web copy) is text.
        guard board.string(forType: .string) == nil else { return [] }
        if let png = board.data(forType: .png) { return [(png, "image.png", false)] }
        if let tiff = board.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) { return [(png, "image.png", false)] }
        return []
    }

    /// Files dropped from Finder land where they are dropped, saved and
    /// linked as a paste of them is; text drags stay AppKit's.
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        blockDragOperation(sender) ?? super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        blockDragOperation(sender) ?? super.draggingUpdated(sender)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        showDrop(at: nil)
        super.draggingExited(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer { session?.keepInPage() }
        if let dropped = performBlockDrop(sender) { return dropped }
        let board = sender.draggingPasteboard
        guard sender.draggingSource as? NSTextView !== self, isEditable,
              board.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) else {
            // Words dropped on a page's card would land in the lines it hides, on a saved post in its Markdown.
            let spot = convert(sender.draggingLocation, from: nil)
            if pageCard(at: spot) != nil || post(at: spot) != nil { NSSound.beep(); return false }
            return super.performDragOperation(sender)
        }
        let spot = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
        setSelectedRange(NSRange(location: min(spot, (string as NSString).length), length: 0))
        window?.makeFirstResponder(self)
        return pasteAsKore(board)
    }

    /// A typed space or tab runs Meowdown's typing rules (substitutions,
    /// `[] ` tasks); Backspace right after a substitution undoes it.
    override func insertText(_ string: Any, replacementRange: NSRange) {
        undoableTyping = nil
        let typed = (string as? String) ?? (string as? NSAttributedString)?.string
        if let typed, changeAtPost(replacementRange.location == NSNotFound ? selectedRange() : replacementRange, typed) { flushComposition(); return }
        if let typed, typeBesidePictures(typed, replacementRange: replacementRange) { flushComposition(); return }
        let isKept = typed.map { changeKeepingLines(replacementRange.location == NSNotFound ? selectedRange() : replacementRange, $0) } ?? false
        if !isKept {
            endTyping(before: replacementRange)
            super.insertText(string, replacementRange: replacementRange)
        }
        flushComposition()
        guard typed == " " || typed == "\t", !hasMarkedText() else { return }
        applyTypingRule(TypingRules.afterSpace)
    }

    /// A word replaced whole (a correction, a text replacement) can start with
    /// letters Kore wrote, as the first of an empty line is. AppKit adds what
    /// replaces it to the keys typed since and loses their Undo, so it starts
    /// a step of its own. The letter before the caret is always one of those
    /// keys: an accent picked for it stays in their step.
    private func endTyping(before replaced: NSRange) {
        guard replaced.location != NSNotFound, replaced.length > 0, !hasMarkedText(),
              replaced != NSRange(location: selectedRange().location - 1, length: 1) else { return }
        breakUndoCoalescing()
    }

    /// The plain insert, for MacPictureBlocks' own typing beside pictures.
    func insertTextIgnoringPictures(_ string: String, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if closesPosts, isEditable, let post = selectedPost { writeUnder(post) }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        flushComposition()
    }

    override func unmarkText() {
        super.unmarkText()
        flushComposition()
    }

    /// Once nothing is being composed, the lines typed meanwhile take their style.
    private func flushComposition() {
        guard !hasMarkedText(), let storage = textStorage, let styler = storage.delegate as? MacMarkdownStyler else { return }
        styler.flushComposition(storage, caret: selectedRange().location)
    }

    /// The substitution just made, while the caret sits right after it.
    private var undoableTyping: (range: NSRange, original: String)?

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        var ranges = ranges
        if ranges.count == 1, isPressing { ranges = [NSValue(range: outOfBreak(ranges[0].rangeValue))] }
        // A post is a closed block (PostBlock), before its own pictures: a
        // caret set on one of them passes over the post, not onto the picture.
        if ranges.count == 1, closesPosts { ranges = [outOfPosts(ranges[0])] }
        // A picture is one solid block (ImageAtoms): the caret steps over it,
        // a selection takes it whole, never a part of its syntax.
        if ranges.count == 1, let storage = textStorage, picturesAreBlocks {
            let proposed = ranges[0].rangeValue
            let snapped = ImageAtoms.snap(proposed, previous: selectedRange(), in: storage.string as NSString)
            // The stop past a picture can be a post.
            if snapped != proposed { ranges = [closesPosts ? outOfPosts(NSValue(range: snapped)) : NSValue(range: snapped)] }
        }
        let hadCells = selectsCells
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if hadCells || selectsCells { needsDisplay = true }
        if let undo = undoableTyping, selectedRange() != NSRange(location: NSMaxRange(undo.range), length: 0) { undoableTyping = nil }
        updateSelectedPicture()
        placePostRing()
        followCaretSoon()
    }

    override func resignFirstResponder() -> Bool {
        defer { followCaretSoon() }
        return super.resignFirstResponder()
    }

    private func outOfPosts(_ range: NSValue) -> NSValue {
        NSValue(range: PostBlock.snap(range.rangeValue, previous: selectedRange(), in: string as NSString, zoom: styler?.zoom))
    }

    // MARK: Pictures

    /// The embed of the picture selected whole: it wears the accent ring
    /// (set only by MacPictureBlocks as the selection moves).
    var selectedPicture: NSRange?
    /// Opens a picture large, on its own page (the name as written).
    var onOpenPicture: ((String) -> Void)?

    /// Applies `rule` to the caret's line up to the caret; true when it changed it.
    @discardableResult
    private func applyTypingRule(_ rule: (String) -> TypingRules.Edit?) -> Bool {
        guard let storage = textStorage, selectedRange().length == 0 else { return false }
        let caret = selectedRange().location
        guard inFence?(caret) != true else { return false }
        let text = storage.string as NSString
        let line = text.paragraphRange(for: NSRange(location: caret, length: 0))
        guard let edit = rule(text.substring(with: NSRange(location: line.location, length: caret - line.location))) else { return false }
        let range = NSRange(location: line.location + edit.range.location, length: edit.range.length)
        let length = (edit.replacement as NSString).length
        type(edit.replacement, in: range, caret: caret + length - range.length)
        undoableTyping = edit.undoable ? (NSRange(location: range.location, length: length), edit.original) : nil
        return true
    }

    override func insertNewline(_ sender: Any?) {
        guard let storage = textStorage else { return super.insertNewline(sender) }
        if changeAtPost(selectedRange(), "\n") || openSelectedPicture() || openSelectedPage() { return }
        // In code, Return is a new line and nothing else.
        if inFence?(selectedRange().location) == true { return plainNewline(sender, nest: shownLine(at: selectedRange().location).nest) }
        undoableTyping = nil
        stepOutOfClosingLink()
        applyTypingRule(TypingRules.atReturn)
        // In an open page's title Return starts the page's first line.
        if splitZoomedTitle() { return }
        let text = storage.string as NSString
        let sel = selectedRange()
        let (_, content, raw, nest) = shownLine(at: sel.location)
        // Return at the end of a heading starts a bullet (Settings > Writing).
        if MacAppearance.bulletAfterHeading, sel.length == 0, sel.location == NSMaxRange(content),
           raw.range(of: #"^#{1,6} \S"#, options: .regularExpression) != nil {
            insertText("\n" + nest + "- ", replacementRange: sel)
            return
        }
        // At the very end of an X post's card the next item starts under it,
        // never a new line of the saved post (BlockGaps, as the iPhone).
        if sel.length == 0, let next = BlockGaps.returnLeavingCard(at: sel.location, in: text) {
            insertText(next, replacementRange: sel)
            return
        }
        // A quote or a callout goes on; an empty quote line ends it.
        if sel.length == 0, let quote = raw.range(of: #"^(> ?)+"#, options: .regularExpression) {
            let marker = String(raw[quote])
            if raw.trimmingCharacters(in: .whitespaces) == marker.trimmingCharacters(in: .whitespaces) {
                removeMarker(content)
            } else {
                let lead = marker.hasSuffix(" ") ? marker : marker + " "
                insertText("\n" + nest + lead, replacementRange: sel)
            }
            return
        }
        guard let item = ListItem.parse(raw) else { return sel.length == 0 ? returnKeepingLines() : plainNewline(sender, nest: nest) }
        let marker = (raw as NSString).substring(to: item.markerLength)
        if content.length == item.markerLength {
            // An empty nested item steps out a level; at the top, Return ends the list.
            if item.depth > 0, let unit = Self.indentUnit(raw) {
                type("", in: NSRange(location: content.location, length: unit), caret: NSMaxRange(content) - unit)
            } else {
                removeMarker(content)
            }
            return
        }
        // The next task starts open, whatever state this one is in.
        var next = NoteMarks.openMarker(marker)
        // After a folded bullet (`+ `) the new sibling starts open (Tauri).
        if item.kind == .bullet, MacMarkdownStyler.isFoldedBullet(marker) {
            let lead = marker.prefix { $0 == " " || $0 == "\t" }
            next = lead + "-" + marker.dropFirst(lead.count + 1)
        }
        if item.kind == .ordered, let n = Int(marker.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber }) {
            let lead = marker.prefix { $0 == " " || $0 == "\t" }
            let punct = marker.trimmingCharacters(in: .whitespaces).contains(")") ? ")" : "."
            next = "\(lead)\(n + 1)\(punct) "
        }
        // Return at the end of a folded bullet: the new sibling goes after
        // its hidden children, not between it and them (Tauri's doSplitList).
        if item.kind == .bullet, sel.length == 0,
           let split = BlockModel.returnAfterFoldedBullet(sel.location, in: string as NSString), split.at > NSMaxRange(content) {
            insertText(split.insert, replacementRange: NSRange(location: split.at, length: 0))
            // insertText leaves the caret where it was: put it on the new line.
            setSelectedRange(NSRange(location: split.caret, length: 0))
            return
        }
        insertText("\n" + nest + next, replacementRange: sel)
    }

    /// The line at `location` as it reads: `content` and its text `raw` leave
    /// out the whitespace an open page hides (and the newline); `nest` is that
    /// whitespace, what a new line on the page starts with.
    func shownLine(at location: Int) -> (line: NSRange, content: NSRange, raw: String, nest: String) {
        let text = string as NSString
        let line = text.paragraphRange(for: NSRange(location: location, length: 0))
        let item = styler?.zoomedItem(in: text)
        let lead = item?.lead(of: line, in: text) ?? 0
        let whole = MacMarkdownStyler.trimmingNewline(line, text)
        let content = NSRange(location: whole.location + lead, length: whole.length - lead)
        let nest = item.map { line.location > $0.root.location ? $0.hang : "" } ?? ""
        return (line, content, text.substring(with: content), nest)
    }

    /// A new line with no rule of its own, under the open page's title.
    private func plainNewline(_ sender: Any?, nest: String) {
        nest.isEmpty ? super.insertNewline(sender) : insertText("\n" + nest, replacementRange: selectedRange())
    }

    /// Return with the selection in the zoomed item's own line: what follows
    /// it becomes the item's first line (ZoomedItem.split).
    private func splitZoomedTitle() -> Bool {
        let text = string as NSString
        guard let edit = styler?.zoomedItem(in: text)?.split(selectedRange(), in: text) else { return false }
        type(edit.replacement, in: edit.range, caret: edit.caret)
        return true
    }

    /// Return never splits a link that ends its line (BlockGaps.returnCaret).
    private func stepOutOfClosingLink() {
        guard selectedRange().length == 0 else { return }
        let caret = selectedRange().location
        let at = BlockGaps.returnCaret(at: caret, in: string as NSString)
        if at != caret { setSelectedRange(NSRange(location: at, length: 0)) }
    }

    /// The length of a line's first indent level: a tab, or two spaces.
    private static func indentUnit(_ raw: String) -> Int? {
        raw.hasPrefix("\t") ? 1 : raw.hasPrefix("  ") ? 2 : nil
    }

    /// Shift-Return: a new line in the same block, never U+2028 in the file.
    /// In a list item the line lines up under the item's text.
    override func insertLineBreak(_ sender: Any?) {
        if changeAtPost(selectedRange(), "\n") { return }
        if splitZoomedTitle() { return }
        let sel = selectedRange()
        let (_, _, raw, nest) = shownLine(at: sel.location)
        var hang = ""
        if inFence?(sel.location) != true, let item = ListItem.parse(raw) {
            let marker = (raw as NSString).substring(to: item.markerLength)
            let indent = marker.prefix { $0 == " " || $0 == "\t" }
            hang = String(indent) + String(repeating: " ", count: (marker as NSString).length - (String(indent) as NSString).length)
        }
        typePasted("\n" + nest + hang, in: sel)
    }

    /// A delete key is being carried out, not an edit of the app's own: every
    /// AppKit delete command, back or forward, is named `delete…`.
    private(set) var isDeleting = false

    /// Runs an edit the app makes in place of the delete key being carried out.
    func asOwnEdit(_ edit: () -> Void) {
        let wasDeleting = isDeleting
        isDeleting = false
        defer { isDeleting = wasDeleting }
        edit()
    }

    override func doCommand(by selector: Selector) {
        let name = NSStringFromSelector(selector), before = selectedRange()
        let up = selector == #selector(moveUp(_:)), isVertical = up || selector == #selector(moveDown(_:))
        let column = isVertical ? columnForArrows(from: up ? before.location : NSMaxRange(before)) : nil
        arrowColumn = nil
        isDeleting = name.hasPrefix("delete")
        defer { isDeleting = false }
        super.doCommand(by: selector)
        if name.hasPrefix("move") { passBreaks(from: before, column: column, up: up) { super.doCommand(by: selector) } }
        if let column { arrowColumn = (selectedRange().location, column) }
    }

    /// The column the last arrow up or down kept, and where it left the caret.
    var arrowColumn: (caret: Int, x: CGFloat)?

    /// Backspace right after a block's marker (list, task, heading, quote)
    /// takes the marker off whole and keeps the text; a nested item first
    /// steps out a level (Meowdown's list keymap).
    override func deleteBackward(_ sender: Any?) {
        guard let storage = textStorage, selectedRange().length == 0 else {
            if !changeAtPost(selectedRange(), "") { super.deleteBackward(sender) }
            return
        }
        let text = storage.string as NSString
        let caret = selectedRange().location
        // Backspace after a picture selects it first; a second one deletes it.
        if picturesAreBlocks, undoableTyping == nil, let atom = ImageAtoms.backspace(at: caret, in: text) {
            setSelectedRange(atom)
            return
        }
        if undoableTyping == nil, selectPageBeside(forward: false) || selectPostBeside(forward: false) { return }
        if let undo = undoableTyping {
            undoableTyping = nil
            if caret == NSMaxRange(undo.range), NSMaxRange(undo.range) <= text.length {
                type(undo.original, in: undo.range, caret: undo.range.location + (undo.original as NSString).length)
                return
            }
        }
        guard caret > 0 else { return super.deleteBackward(sender) }
        // The zoomed item stays one: nothing goes before its first letter.
        if let item = styler?.zoomedItem(in: text), caret <= item.title(in: text).location { return }
        let (line, content, raw, _) = shownLine(at: caret)
        let offset = caret - content.location
        let inCode = inFence?(caret) == true
        if offset == 0, !inCode, deleteBreak(above: line, lead: content.location - line.location) { return }
        if offset == 0, let edit = ZoomedItem.joined(line, lead: content.location - line.location, code: inCode, in: text) {
            return type(edit.replacement, in: edit.range, caret: edit.caret)
        }
        guard !inCode else { return super.deleteBackward(sender) }
        if let item = ListItem.parse(raw), offset == item.markerLength {
            if item.depth > 0, let unit = Self.indentUnit(raw) {
                type("", in: NSRange(location: content.location, length: unit), caret: caret - unit)
            } else {
                let indent = (String(raw.prefix { $0 == " " || $0 == "\t" }) as NSString).length
                removeMarker(NSRange(location: content.location + indent, length: item.markerLength - indent))
            }
            return
        }
        if let block = raw.range(of: #"^(#{1,6} |(> ?)+)"#, options: .regularExpression),
           offset == (String(raw[block]) as NSString).length {
            removeMarker(NSRange(location: content.location, length: offset))
            return
        }
        super.deleteBackward(sender)
    }

    /// Delete before a page's card selects it, as Backspace after one; at a
    /// line's visible end it brings the next line up, past what is hidden.
    override func deleteForward(_ sender: Any?) {
        guard selectedRange().length == 0 else {
            if !changeAtPost(selectedRange(), "") { super.deleteForward(sender) }
            return
        }
        undoableTyping = nil
        if selectPageBeside(forward: true) || selectPostBeside(forward: true) { return }
        guard let styler else { return super.deleteForward(sender) }
        let text = string as NSString
        let caret = selectedRange().location
        let (line, content, _, _) = shownLine(at: caret)
        let end = styler.hiddenIdTail(at: caret, in: text)?.location ?? NSMaxRange(content)
        guard caret >= end, NSMaxRange(line) < text.length else { return super.deleteForward(sender) }
        // What follows the zoomed block is out of sight: nothing joins it.
        if let zoom = styler.zoom, NSMaxRange(line) >= NSMaxRange(zoom) { return }
        let next = text.paragraphRange(for: NSRange(location: NSMaxRange(line), length: 0))
        // A code block, a table or an X card starts as it is written.
        let isCode = inFence?(caret) == true || BlockModel.atom(at: next, in: text, fences: styler.fences) != nil
        guard let edit = ZoomedItem.joined(next, lead: styler.hiddenLead(of: next, in: text), code: isCode, in: text) else { return super.deleteForward(sender) }
        type(edit.replacement, in: edit.range, caret: edit.caret)
    }

    /// Tab and Shift-Tab nest a list item.
    override func insertTab(_ sender: Any?) {
        if !nestPost(by: 1), !indentListLine(by: 1) { super.insertTab(sender) }
    }

    override func insertBacktab(_ sender: Any?) {
        if !nestPost(by: -1), !indentListLine(by: -1) { super.insertBacktab(sender) }
    }

    private func indentListLine(by step: Int) -> Bool {
        guard let storage = textStorage else { return false }
        let text = storage.string as NSString
        let sel = selectedRange()
        let (line, content, raw, _) = shownLine(at: sel.location)
        guard ListItem.parse(raw) != nil else { return false }
        // The zoomed item stays where it is, with what is under it.
        if styler?.isZoomedTitle(line, in: text) == true { return true }
        if step > 0 {
            let at = NSRange(location: content.location, length: 0)
            guard shouldChangeText(in: at, replacementString: "\t") else { return true }
            storage.replaceCharacters(in: at, with: "\t")
            didChangeText()
            setSelectedRange(NSRange(location: sel.location + 1, length: sel.length))
        } else {
            guard let remove = Self.indentUnit(raw) else { return true }
            let r = NSRange(location: content.location, length: remove)
            guard shouldChangeText(in: r, replacementString: "") else { return true }
            storage.replaceCharacters(in: r, with: "")
            didChangeText()
            // Both ends follow their words: a selection that began in the
            // indentation gone is shorter by it.
            let start = max(content.location, sel.location - remove), end = max(start, NSMaxRange(sel) - remove)
            setSelectedRange(NSRange(location: start, length: end - start))
        }
        return true
    }

    /// Wraps the selection in a Markdown mark (⌘B, ⌘I, ⌘⇧X, ⌘E, ⌘⇧H).
    func wrap(_ mark: String) {
        let sel = selectedRange()
        guard let storage = textStorage else { return }
        let text = storage.string as NSString
        let inner = text.substring(with: sel)
        let m = mark.count
        // Already wrapped: unwrap.
        if sel.location >= m, NSMaxRange(sel) + m <= text.length,
           text.substring(with: NSRange(location: sel.location - m, length: m)) == mark,
           text.substring(with: NSRange(location: NSMaxRange(sel), length: m)) == mark {
            let outer = NSRange(location: sel.location - m, length: sel.length + 2 * m)
            insertText(inner, replacementRange: outer)
            setSelectedRange(NSRange(location: outer.location, length: sel.length))
            return
        }
        insertText(mark + inner + mark, replacementRange: sel)
        selectBeforeCaret(sel.length, skipping: m)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        defer { session?.keepInPage() }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if runOnPost(event) { return true }
        if let block = BlockKey(event), onBlockKey?(block) == true { return true }
        if flags == .command {
            switch key {
            case "b": wrap("**"); return true
            case "i": wrap("*"); return true
            case "e": wrap("`"); return true
            case "k" where selectedRange().length > 0: if onLinkMenu?() == true { return true }
            case "\r": toggleTaskAtCaret(); return true
            default: break
            }
        } else if flags == [.command, .option], key == "[" || key == "]" {
            // ⌥⌘[ folds the heading's section, ⌥⌘] opens it (heading-fold-plugin).
            onFold?(key == "]")
            return true
        } else if flags == [.command, .option], key == "p" {
            // ⌥⌘P makes the caret's block a page, or a page a block (page-block-commands).
            session?.togglePage()
            return true
        } else if flags == [.command, .shift], event.keyCode == 47 || event.keyCode == 43 {
            // ⌘⇧. zooms into the caret's block, ⌘⇧, back out one level
            // (block-zoom-plugin). By key code: Shift turns the keys into > and <.
            onZoom?(event.keyCode == 47)
            return true
        } else if flags == [.command, .shift] {
            switch key {
            case "x": wrap("~~"); return true
            case "h": wrap("=="); return true
            case "j": onAIMenu?(); return onAIMenu != nil
            case "k": insertWikiLink(); return true
            // ⇧⌘M moves the caret's block to a note (move-branch-picker).
            case "m": session?.pickNoteToMove(); return true
            // ⌘⇧D duplicates the caret's block (⌘D stays Today).
            case "d": onDuplicateBlock?(); return onDuplicateBlock != nil
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    /// ⌘1…6, ⌘0, ⌘⇧7/8/9, ⌘] and ⌘[: true when the key did its work.
    var onBlockKey: ((BlockKey) -> Bool)?

    /// ⌘⇧K: `[[` and `]]` around the selection, the caret inside, so the
    /// note suggestions open (Tauri's insert wikilink).
    private func insertWikiLink() {
        let sel = selectedRange()
        let inner = (string as NSString).substring(with: sel)
        insertText("[[" + inner + "]]", replacementRange: sel)
        selectBeforeCaret(sel.length, skipping: 2)
    }

    /// Selects the words just written with `closing` characters after them,
    /// counted back from the caret: a break may have gone in above (BlockGaps).
    private func selectBeforeCaret(_ length: Int, skipping closing: Int) {
        setSelectedRange(NSRange(location: selectedRange().location - closing - length, length: length))
    }

    /// Folds (false) or opens (true) the caret's heading section.
    var onFold: ((Bool) -> Void)?
    var onUnfoldAll: (() -> Void)?
    /// Zooms into the caret's block (true) or out one level (false).
    var onZoom: ((Bool) -> Void)?
    /// ⌥⇧↑ / ⌥⇧↓ (and meowdown's ⌥↑ / ⌥↓): swaps the caret's block with its sibling above (true) or below.
    var onMoveBlock: ((Bool) -> Bool)?
    /// ⌘⇧D: the caret's block again under itself.
    var onDuplicateBlock: (() -> Void)?
    /// The block line a pointer at a point shows the grip for (BlockHandle).
    var onGripLine: ((NSPoint) -> NSRange?)?
    /// A list level's width (the styler's listStep), for the marker column.
    var onGripStep: (() -> CGFloat)?
    /// A block from another note's grip, as it lands here (BlockDragOut).
    var onLandBlock: ((String, any NSDraggingInfo) -> String)?
    /// One card per whole selected block (BlockSelect), the iPhone's
    /// (Mario 2026-12-21): drawn beneath the text so it stays crisp.
    var blockWashes: [NSRect] = [] {
        didSet { if oldValue != blockWashes { needsDisplay = true } }
    }
    /// The blocks those cards are for, while whole blocks are selected.
    var cardedBlocks: [NSRange] = []

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        drawSelectedCells(in: rect)
        let shown = blockWashes.filter { $0.intersects(rect) }
        guard !shown.isEmpty else { return }
        MacTokens.ns(.surfaceHover).setFill()
        for wash in shown { NSBezierPath(roundedRect: wash, xRadius: MacTokens.radiusXl, yRadius: MacTokens.radiusXl).fill() }
    }
    private(set) lazy var grip: BlockGrip = {
        let g = BlockGrip(frame: .zero)
        g.isHidden = true
        return g
    }()
    private(set) lazy var dropLine = BlockDropLine(frame: .zero)
    /// A grip drag is under way: the grip stays where it was picked up.
    var gripDragging = false
    /// The landing place `showDrop` shows.
    var shownDrop: Int?

    override func keyDown(with event: NSEvent) {
        // meowdown's Alt-ArrowUp / Alt-ArrowDown: "Move the block or list item".
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        // Typing hides the grip until the pointer moves again.
        hideGrip()
        if flags == .option || flags == [.option, .shift], event.keyCode == 126 || event.keyCode == 125, let move = onMoveBlock {
            if !move(event.keyCode == 126) { NSSound.beep() }
            return
        }
        // A key that changes the text is timed until its change is drawn.
        let (started, length) = (DispatchTime.now().uptimeNanoseconds, textStorage?.length)
        super.keyDown(with: event)
        session?.keepInPage()
        guard textStorage?.length != length else { return }
        SpeedRecorder.shared.began("keystroke")
        ActionSignpost.afterCommit { Perf.shared.record("keystroke", ms: Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        // A right-click on a task's box picks its state.
        let point = convert(event.locationInWindow, from: nil)
        if let start = taskBox(at: point), let states = taskMenu(lineStart: start) { return states }
        // One on a saved post has the post's verbs, the post selected.
        postWords?.finish()
        if isEditable, let post = post(at: point), let verbs = session?.blockMenu(at: post.range.location)?.menu {
            placeGrip(at: point)
            selectPost(at: post.range.location)
            return verbs
        }
        if let looks = linkLookMenu(at: point) { return looks }
        let menu = super.menu(for: event) ?? NSMenu()
        menu.insertItem(.separator(), at: 0)
        if let peek = peekItem(for: event) {
            menu.insertItem(.separator(), at: 0)
            menu.insertItem(peek, at: 0)
        }
        if zoomBar != nil {
            let out = NSMenuItem(title: "Zoom Out", action: #selector(zoomOutAction), keyEquivalent: ",")
            out.keyEquivalentModifierMask = [.command, .shift]; out.target = self
            menu.insertItem(out, at: 0)
        }
        for (title, up) in [("Move Block Down", false), ("Move Block Up", true)] {
            let move = NSMenuItem(title: title, action: up ? #selector(moveUpAction) : #selector(moveDownAction),
                                  keyEquivalent: String(Character(UnicodeScalar(up ? NSUpArrowFunctionKey : NSDownArrowFunctionKey)!)))
            move.keyEquivalentModifierMask = [.option, .shift]; move.target = self
            menu.insertItem(move, at: 0)
        }
        let zoom = NSMenuItem(title: "Zoom Into Block", action: #selector(zoomInAction), keyEquivalent: ".")
        zoom.keyEquivalentModifierMask = [.command, .shift]; zoom.target = self
        menu.insertItem(zoom, at: 0)
        menu.insertItem(.separator(), at: 0)
        let all = NSMenuItem(title: "Unfold All Sections", action: #selector(unfoldAllAction), keyEquivalent: "")
        all.target = self
        menu.insertItem(all, at: 0)
        let open = NSMenuItem(title: "Unfold Section", action: #selector(unfoldAction), keyEquivalent: "]")
        open.keyEquivalentModifierMask = [.command, .option]; open.target = self
        menu.insertItem(open, at: 0)
        let fold = NSMenuItem(title: "Fold Section", action: #selector(foldAction), keyEquivalent: "[")
        fold.keyEquivalentModifierMask = [.command, .option]; fold.target = self
        menu.insertItem(fold, at: 0)
        return menu
    }

    /// Sets a task's state from its box's menu (the line start, the state).
    var onSetTask: ((Int, NoteMarks.TaskState) -> Void)?

    @objc private func foldAction() { onFold?(false) }
    @objc private func unfoldAction() { onFold?(true) }
    @objc private func unfoldAllAction() { onUnfoldAll?() }
    @objc private func zoomInAction() { onZoom?(true) }
    @objc private func zoomOutAction() { onZoom?(false) }
    @objc private func moveUpAction() { _ = onMoveBlock?(true) }
    @objc private func moveDownAction() { _ = onMoveBlock?(false) }

    // MARK: Focus mode (focus-mode-plugin)

    private lazy var veil: FocusVeil = {
        let v = FocusVeil()
        v.autoresizingMask = [.width, .height]
        return v
    }()

    /// Dims every paragraph but the caret's, while the editor has focus.
    func updateFocusVeil() {
        guard MacAppearance.focusMode, window?.firstResponder === self,
              let manager = textLayoutManager, let content = manager.textContentManager,
              let location = content.location(content.documentRange.location, offsetBy: min(selectedRange().location, (string as NSString).length)) else {
            if veil.superview != nil { veil.removeFromSuperview() }
            return
        }
        let text = string as NSString
        let paragraph = text.paragraphRange(for: NSRange(location: min(selectedRange().location, text.length), length: 0))
        var hole = NSRect.zero
        manager.ensureLayout(for: NSTextRange(location: location))
        if let start = content.location(content.documentRange.location, offsetBy: paragraph.location),
           let end = content.location(start, offsetBy: paragraph.length),
           let range = NSTextRange(location: start, end: end) {
            manager.enumerateTextLayoutFragments(from: range.location, options: [.ensuresLayout]) { fragment in
                guard fragment.rangeInElement.location.compare(range.endLocation) == .orderedAscending else { return false }
                hole = hole == .zero ? fragment.layoutFragmentFrame : hole.union(fragment.layoutFragmentFrame)
                return true
            }
        }
        hole = hole.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        hole = NSRect(x: 0, y: hole.minY - 2, width: bounds.width, height: hole.height + 4)
        if veil.superview == nil { veil.frame = bounds; addSubview(veil) }
        veil.hole = hole
        veil.color = backgroundColor
    }

    /// ⌘↩ ticks the task on the caret's line, or makes the line a task.
    func toggleTaskAtCaret() {
        guard let storage = textStorage else { return }
        let text = storage.string as NSString
        let line = text.paragraphRange(for: NSRange(location: selectedRange().location, length: 0))
        let raw = text.substring(with: MacMarkdownStyler.trimmingNewline(line, text))
        if let item = ListItem.parse(raw), item.kind.task != nil {
            onToggleTask?(line.location)
            return
        }
        let lead = raw.prefix { $0 == " " || $0 == "\t" }
        let rest = raw.dropFirst(lead.count)
        let body = ListItem.parse(raw).map { String(raw.dropFirst($0.markerLength)) } ?? String(rest)
        let replaced = "\(lead)- [ ] \(body)"
        let r = MacMarkdownStyler.trimmingNewline(line, text)
        insertText(replaced, replacementRange: r)
    }
}

/// A folded heading: the heading, then a "…" pill saying its section is shut.
/// A `---` line as Tauri's divider: one hairline in the rule ink across
/// the text column, the dashes themselves out of sight.
final class MacRuleFragment: NSTextLayoutFragment {
    weak var host: NSView?

    private var columnWidth: CGFloat {
        (host as? NSTextView)?.textContainer?.size.width ?? layoutFragmentFrame.width
    }

    override var renderingSurfaceBounds: CGRect {
        super.renderingSurfaceBounds.union(CGRect(x: -layoutFragmentFrame.minX, y: 0, width: columnWidth, height: layoutFragmentFrame.height))
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        var ink = NSColor.gray.cgColor
        (host?.effectiveAppearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            ink = MacTokens.ruleNS.cgColor
        }
        let padding = (host as? NSTextView)?.textContainer?.lineFragmentPadding ?? 0
        let mid = (textLineFragments.first?.typographicBounds.midY ?? layoutFragmentFrame.height / 2)
        let scale = host?.window?.backingScaleFactor ?? 2
        let y = ((point.y + mid) * scale).rounded() / scale
        context.saveGState()
        context.setFillColor(ink)
        context.fill(CGRect(x: point.x - layoutFragmentFrame.minX + padding, y: y, width: columnWidth - padding * 2, height: 1))
        context.restoreGState()
    }
}

final class MacFoldedFragment: NSTextLayoutFragment {
    override var renderingSurfaceBounds: CGRect {
        super.renderingSurfaceBounds.union(CGRect(x: 0, y: 0, width: layoutFragmentFrame.width + 60, height: layoutFragmentFrame.height))
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        super.draw(at: point, in: context)
        guard let line = ownLines.last else { return }
        let bounds = line.typographicBounds
        let pill = CGRect(x: point.x + bounds.maxX + 8, y: point.y + bounds.midY - 9, width: 30, height: 18)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.current = previous }
        MacTokens.ns(.surfaceHover).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 9, yRadius: 9).fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: MacTokens.inter(MacTokens.textXs, .medium), .foregroundColor: MacTokens.ns(.textSecondary)]
        let dots = "…" as NSString
        let size = dots.size(withAttributes: attrs)
        dots.draw(at: CGPoint(x: pill.midX - size.width / 2, y: pill.midY - size.height / 2), withAttributes: attrs)
    }
}

/// The veil focus mode lays over the text, open over the caret's paragraph.
final class FocusVeil: NSView {
    var hole: NSRect = .zero { didSet { if hole != oldValue { needsDisplay = true } } }
    var color: NSColor = .textBackgroundColor
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(rect: bounds)
        path.append(NSBezierPath(rect: hole).reversed)
        color.withAlphaComponent(0.7).setFill()
        path.fill()
    }
}

/// What a text view draws and names for VoiceOver, one kind of it, top down.
/// Each stays the same object from one question to the next, brought up to
/// date: AppKit holds none of them, and VoiceOver on one that was replaced
/// was on nothing.
@MainActor final class DrawnElements {
    private var kept: [NSAccessibilityElement] = []
    private var used = 0

    func startOver() { used = 0 }

    func next<Element: NSAccessibilityElement>(_ make: () -> Element) -> Element {
        defer { used += 1 }
        if used < kept.count, let same = kept[used] as? Element { return same }
        let made = make()
        kept.append(made)
        return made
    }
}

/// A drawn X byline for VoiceOver and UI tests: a button that opens the post.
final class MacPostBylineElement: NSAccessibilityElement {
    var post: URL?
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityPerformPress() -> Bool {
        guard let post else { return false }
        // Accessibility asks on the main thread.
        MainActor.assumeIsolated {
            if let session = MacSession.current { session.openWeb(post) } else { NSWorkspace.shared.open(post) }
        }
        return true
    }
}
