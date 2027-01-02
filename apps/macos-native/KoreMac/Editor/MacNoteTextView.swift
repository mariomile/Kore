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
            if string.attribute(.macUnseen, at: 0, effectiveRange: nil) != nil {
                return MacUnseenFragment(textElement: textElement, range: textElement.elementRange)
            }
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
                || string.attribute(.macFold, at: 0, effectiveRange: nil) != nil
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
    /// The asset `name` filled with `ink`.
    func drawIcon(_ name: String, in rect: CGRect, ink: NSColor, context: CGContext) {
        guard let mask = NSImage(named: name)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        context.saveGState()
        // The view is flipped; a CGImage mask draws upright only unflipped.
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        let local = CGRect(origin: .zero, size: rect.size)
        context.clip(to: local, mask: mask)
        context.setFillColor(ink.cgColor)
        context.fill(local)
        context.restoreGState()
    }

    /// The paragraph's offset in the note.
    var paragraphStart: Int? {
        guard let content = textLayoutManager?.textContentManager else { return nil }
        return content.offset(from: content.documentRange.location, to: rangeInElement.location)
    }

    /// The room above a note's first line that TextKit drops, for what draws
    /// in it (a picture, a card's edge, a table's header) and for the title;
    /// 0 on any other line. The text starts that much lower on the page (`layoutColumn`).
    var openingRoom: CGFloat {
        guard let start = textLayoutManager?.documentRange.location, rangeInElement.location.compare(start) == .orderedSame,
              let string = (textElement as? NSTextParagraph)?.attributedString else { return 0 }
        return string.openingRoom
    }

    /// How far down a block reaches when its last line is the note's last
    /// paragraph: the room it keeps under its words. TextKit's frame leaves
    /// that room out there, or holds the page's empty last line as well.
    private var closingBottom: CGFloat? {
        guard let end = textLayoutManager?.documentRange.endLocation, rangeInElement.endLocation.compare(end) == .orderedSame,
              let string = (textElement as? NSTextParagraph)?.attributedString, string.length > 0,
              string.attribute(.macBlock, at: 0, effectiveRange: nil) != nil || string.attribute(.macTable, at: 0, effectiveRange: nil) != nil,
              let style = string.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle,
              let last = ownLines.last else { return nil }
        return last.typographicBounds.maxY + style.paragraphSpacing
    }

    /// The fragment's frame with the room it draws in above and under it.
    var drawnFrame: CGRect {
        let frame = layoutFragmentFrame, room = openingRoom
        return CGRect(x: frame.minX, y: frame.minY - room, width: frame.width, height: (closingBottom ?? frame.height) + room)
    }
}

extension NSAttributedString {
    /// The room its first line draws in above its letters: the space before
    /// the paragraph, and the line spacing TextKit keeps above any line but
    /// a text's first.
    var openingRoom: CGFloat {
        guard length > 0, let style = attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle else { return 0 }
        let drawn: [NSAttributedString.Key] = [.macBlock, .macTable, .macImage, .macTitle]
        return drawn.contains { attribute($0, at: 0, effectiveRange: nil) != nil } ? style.paragraphSpacingBefore + style.lineSpacing : 0
    }
}

/// A list line that draws its bullet dot or round checkbox in the gutter,
/// centred on the first line's capitals: Kore's markers, not characters.
final class MacMarkerFragment: NSTextLayoutFragment, MacImageWaiter {
    var marker: MacListMarker?
    var padding: CGFloat = 0
    weak var host: NSView?
    /// A task's circle is as tall as the text is set.
    static var box: CGFloat { MacMarkdownStyler.bodySize }

    override var renderingSurfaceBounds: CGRect {
        let drawn = drawnFrame
        return super.renderingSurfaceBounds
            .union(CGRect(x: -40, y: -4, width: 80, height: layoutFragmentFrame.height + 8))
            .union(CGRect(x: -drawn.minX, y: -openingRoom, width: columnWidth, height: drawn.height))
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

    /// Whether its words start at the column's right edge (the styler's `setDirection`).
    var isRightToLeft: Bool {
        guard let words = textLineFragments.first?.attributedString, words.length > 0 else { return false }
        return (words.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.baseWritingDirection == .rightToLeft
    }

    /// Seconds since its box was ticked, while that shows.
    private var turnAge: CFTimeInterval? {
        // Drawn on the main thread, as all of the page.
        MainActor.assumeIsolated {
            guard let turn = (host as? MacNoteTextView)?.boxTurn, turn.left > 0, turn.line == paragraphStart else { return nil }
            return turn.age
        }
    }

    /// The marker's frame in this fragment's coordinates.
    var markerFrame: CGRect? {
        guard let marker, let line = textLineFragments.first else { return nil }
        let bounds = line.typographicBounds
        let centerY = marker.top.map { bounds.minY + $0 } ?? capMiddle(of: line, in: marker.font)
        let x = -layoutFragmentFrame.minX + (isRightToLeft ? columnWidth - padding - marker.center : padding + marker.center)
        let size: CGFloat = marker.kind == .bullet ? 5 : Self.box
        return CGRect(x: x - size / 2, y: centerY - size / 2, width: size, height: size)
    }

    /// An open task's state the box alone can't say ("in progress",
    /// "deferred"), as a small muted pill after its last word.
    private func drawPill(for kind: NoteLine.Item.Mark, at point: CGPoint, in context: CGContext) {
        guard let words = kind.task?.pill, let line = ownLines.last, line.characterRange.length > 0 else { return }
        var fill = NSColor.gray, ink = NSColor.gray
        (host?.effectiveAppearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            fill = MacTokens.ns(.surfaceActive).usingColorSpace(.sRGB) ?? fill
            ink = MacTokens.ns(.textMuted).usingColorSpace(.sRGB) ?? ink
        }
        let label = NSAttributedString(string: words, attributes: [.font: MacTokens.inter(MacTokens.textXs - 1), .foregroundColor: ink])
        let size = label.size()
        let width = size.width + MacTokens.space2 * 2, height = size.height + 2, end = line.lastWordEnd
        let x = isRightToLeft ? end - MacTokens.space2 - width : end + MacTokens.space2
        guard x >= -layoutFragmentFrame.minX, x + width <= columnWidth - layoutFragmentFrame.minX else { return }
        let box = CGRect(x: point.x + x, y: point.y + capMiddle(of: line) - height / 2, width: width, height: height)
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
        // A plain paragraph needs neither chip colours nor a font lookup.
        lazy var font = MacTokens.inter(MacMarkdownStyler.bodySize)
        var fills: [MacChip: CGColor] = [:]
        string.enumerateAttribute(.macChip, in: NSRange(location: 0, length: string.length)) { value, range, _ in
            guard let raw = value as? Int, let chip = MacChip(rawValue: raw) else { return }
            if fills[chip] == nil {
                (host?.effectiveAppearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
                    switch chip {
                    case .accent: fills[chip] = MacTokens.tagFillNS.cgColor
                    case .neutral: fills[chip] = MacTokens.chipNS.cgColor
                    case .mention: fills[chip] = MacTokens.ns(.surfaceActive).cgColor
                    }
                }
            }
            guard let fill = fills[chip] else { return }
            if chip == .mention, let mention = string.attribute(.macMention, at: range.location, effectiveRange: nil) as? MacMention {
                drawMention(mention, range, fill: fill, at: point, in: context)
                return
            }
            let chipFont = string.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont ?? font
            let label = (string.attribute(.macChipLabel, at: range.location, effectiveRange: nil) as? String).map {
                NSAttributedString(string: $0, attributes: [.font: chipFont, .foregroundColor: MacTokens.ns(.text)])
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

    /// The row's lines, and the header's on the surface tone.
    private func drawTable(_ row: MacTableRow, at point: CGPoint, in context: CGContext) {
        var (tone, ink) = (NSColor.gray.cgColor, NSColor.gray.cgColor)
        (host?.effectiveAppearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            (tone, ink) = (MacTokens.ns(.surfaceHover).cgColor, MacTokens.borderNS.cgColor)
        }
        let slice = tableSlice(row).offsetBy(dx: point.x - layoutFragmentFrame.minX, dy: point.y - layoutFragmentFrame.minY)
        // The row of dashes, out of sight.
        guard slice.height > 1 else { return }
        TableGrid(slice: slice, columns: row.columns, isFirst: row.first, isLast: row.last, radius: MacTokens.radiusMd).draw(ink: ink, band: tone, in: context)
    }

    /// The row's part of its table, in the text container: the room over the
    /// first row and under the last is the page's.
    func tableSlice(_ row: MacTableRow) -> CGRect {
        let top = layoutFragmentFrame.minY - openingRoom + (row.first ? MacTokens.space2 : 0)
        let foot = layoutFragmentFrame.minY - openingRoom + drawnFrame.height - (row.last ? MacTokens.space2 : 0)
        return CGRect(x: padding, y: top, width: columnWidth - 2 * padding, height: max(0, foot - top))
    }

    /// Drawn away from its page, as a picture of the line: the words of a wide
    /// table are not laid over it there.
    var isPicture = false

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
            if row.scroll != nil, let cells = row.cells, !isPicture {
                // The words of a table wider than the page are laid over the text.
                let lent = cells.lent(to: self)
                MainActor.assumeIsolated { (host as? MacNoteTextView)?.wideTables?.stage.redraw(cells, lent: lent) }
                return
            }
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
            // The card's opening slice: the byline is its first line.
            let slice = CGRect(x: left + block.inset, y: point.y - openingRoom + MacBlock.outer, width: columnWidth - block.inset, height: drawnFrame.height - MacBlock.outer)
            var end = MacXByline.End.bare
            if block.isEditing { end = .done } else if let view = host as? MacNoteTextView {
                end = .logo(hovered: view.hoveredLogo != nil && view.hoveredLogo == paragraphStart)
            }
            byline.draw(in: MacXByline.frame(in: slice), end: end, context: context, appearance: appearance, waiting: self)
            return
        }
        guard block.kind != MacBlock.post else { return }
        guard block.first, block.kind != MacBlock.code, let line = textLineFragments.first else { return }
        let size = MacBlock.iconSize
        drawIcon(block.icon, in: CGRect(x: left + MacBlock.padding, y: point.y + capMiddle(of: line) - size / 2, width: size, height: size),
                 ink: tint, context: context)
    }

    /// The middle of `line`'s capitals, where an icon beside it is centred.
    func capMiddle(of line: NSTextLineFragment, in font: NSFont = MacTokens.inter(MacMarkdownStyler.bodySize)) -> CGFloat {
        line.typographicBounds.minY + line.glyphOrigin.y - font.capHeight / 2
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        drawBlock(at: point, in: context)
        drawChips(at: point, in: context)
        drawArrow(at: point, in: context, host: host)
        super.draw(at: point, in: context)
        guard let marker, let frame = markerFrame?.offsetBy(dx: point.x, dy: point.y) else { return }
        drawPill(for: marker.kind, at: point, in: context)
        var box = frame, age: CFTimeInterval?
        if marker.kind.task != nil {
            age = turnAge
            let less = frame.width * (1 - TaskTick.scale(age)) / 2
            box = frame.insetBy(dx: less, dy: less)
        }
        context.saveGState()
        (host?.effectiveAppearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            switch marker.kind {
            case .bullet where marker.folded:
                let dot = MacTokens.ns(.accentFill)
                context.setFillColor(dot.withAlphaComponent(0.35).cgColor)
                context.fillEllipse(in: frame.insetBy(dx: -3, dy: -3))
                context.setFillColor(dot.cgColor)
                context.fillEllipse(in: frame)
            case .bullet:
                context.setFillColor(MacTokens.ns(.textSecondary).cgColor)
                context.fillEllipse(in: frame)
            case .task(.todo):
                context.setStrokeColor(MacTokens.ns(.textMuted).cgColor)
                context.setLineWidth(1.5)
                context.strokeEllipse(in: box.insetBy(dx: 0.75, dy: 0.75))
            case .task(.done):
                context.setFillColor(MacTokens.ns(.accentFill).withAlphaComponent(0.55).cgColor)
                context.fillEllipse(in: box)
                context.setStrokeColor(MacTokens.ns(.textOnAccent).cgColor)
                context.setLineWidth(1.6)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                let tick = TaskTick().path(in: box.insetBy(dx: box.width * 0.16, dy: box.height * 0.16))
                context.addPath(tick.trimmedPath(from: 0, to: TaskTick.drawn(age)).cgPath)
                context.strokePath()
            case .task(let state):
                // In progress, dropped, deferred: drawn the same on the iPhone.
                TaskGlyph.draw(state, in: box, accent: MacTokens.ns(.accent).cgColor, muted: MacTokens.ns(.textMuted).cgColor,
                               warning: NSColor(MacTokens.warning).cgColor, context: context)
            }
        }
        context.restoreGState()
    }
}

/// The note's text view: TextKit 2, the Kore reading column centred in the
/// page, clicks on links and checkboxes, Kore's Markdown shortcuts.
final class MacNoteTextView: NSTextView {
    /// Its text, kept here: a layout manager does not hold the content it lays out.
    private var ownContent: NSTextContentStorage?

    /// A note's text view, on a layout that can hide the selection.
    static func make() -> MacNoteTextView {
        let content = NSTextContentStorage(), manager = NoteLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        manager.textContainer = container
        content.addTextLayoutManager(manager)
        let view = MacNoteTextView(frame: .zero, textContainer: container)
        view.ownContent = content
        return view
    }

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

    #if compiler(>=6.4) // The Xcode 26 SDK keeps this method to itself; the bench builds there.
    override func viewportBounds(for controller: NSTextViewportLayoutController) -> CGRect {
        var bounds = super.viewportBounds(for: controller)
        bounds.size.height += foldReach
        return bounds
    }
    #endif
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

    /// Makes the page reach down to `bottom`, for a scroll to there: the scroll
    /// view cuts one short at the page's end, and the text's height can read
    /// short until the lines there are on screen. `sizeToFit` then takes back
    /// what is too much.
    func makeRoom(downTo bottom: CGFloat) {
        guard isPage, frame.height < bottom else { return }
        fittedHeight = bottom
        layingOut { super.setFrameSize(NSSize(width: frame.width, height: bottom)) }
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
        revealCell(at: range.location, isCaret: range.length == 0)
        guard embedded else {
            // An arrow shows the end it moved, by as little as it takes.
            let end = arrow == nil ? range : NSRange(location: movingEnd ?? range.location, length: 0)
            if end.length > 0 || !show(end.location, room: 0) { super.scrollRangeToVisible(range) }
            return
        }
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
        for kept in [bylineElements, pictureElements, boxElements, pageElements, arrowElements] { kept.startOver() }
        let drawn: [Any] = postBylines() + drawnPictures() + drawnTaskBoxes() + drawnFoldArrows() + drawnPages()
        let handle: [Any] = grip.superview === self && !grip.isHidden ? [grip] : []
        return (super.accessibilityChildren() ?? []) + overlays.filter { !$0.isHidden } + handle + drawn
    }

    let bylineElements = DrawnElements(), pictureElements = DrawnElements(), boxElements = DrawnElements(), pageElements = DrawnElements(), arrowElements = DrawnElements()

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
            element.setAccessibilityHelp("Open on X")
            element.setAccessibilityFrame(window.convertToScreen(convert(rect, to: nil)))
            element.setAccessibilityParent(self)
            element.setAccessibilityValue(selectedRange().length > 0 && selectedPost?.range.location == range.location ? "selected" : "")
            element.setAccessibilityIdentifier("editor.xpost")
            found.append(element)
        }
        return found
    }

    private var overlays: [NSView] {
        var views: [NSView] = [titleAccessory, zoomBar, header, footer, pictureHandle].compactMap { $0 }
        views += postWords?.views ?? []
        views += embedViews.values.sorted { $0.frame.minY < $1.frame.minY }
        views += tableHandles?.views ?? []
        views += wideTables?.stage.pressable ?? []
        return views + (agentViews?() ?? [])
    }
    /// The tables wider than the page, once the note shows one.
    var wideTables: MacWideTables?
    /// What changes the table under the pointer by hand (TableHandles.swift).
    var tableHandles: TableHandles?
    /// What agents wrote or show here, laid over the text (MacAgentMarks).
    var agentViews: (() -> [NSView])?
    /// Told once the text is laid out and its cards are placed.
    var onPlaced: (() -> Void)?
    /// Told where the pointer is on the text, nil once it is not.
    var onPointer: ((NSPoint?) -> Void)?

    // MARK: Pointer

    /// Whether the pointer is on the text itself: not on a piece laid over it
    /// (header, properties, cards) nor on anything above the editor in the
    /// window, such as the Settings card or a dialog. AppKit hands the text
    /// view its cursor and hover events by area, whatever covers it, so the
    /// I-beam and the block grip leaked through Settings.
    private func ownsPointer(_ event: NSEvent) -> Bool {
        guard let hit = pointerHit(event) else { return false }
        return !overlays.contains { hit === $0 || hit.isDescendant(of: $0) }
    }

    private var pointerOwned = false
    // TextKit resolves a point once for the cursor, tag, link and footnote
    // checks of this event. Never reuse that position across scrolls or edits.
    private var pointerInsertion: (point: NSPoint, index: Int)?

    private func insertion(at point: NSPoint) -> Int {
        if let pointerInsertion, pointerInsertion.point == point { return pointerInsertion.index }
        return characterIndexForInsertion(at: point)
    }

    /// No area-wide cursor rects: the cursor follows the pointer test above.
    override func resetCursorRects() {}

    override func cursorUpdate(with event: NSEvent) {
        defer { pointerInsertion = nil }
        updatePointer(event)
    }

    /// The text's own cursor (I-beam, or a link's hand) while the pointer is
    /// on the text; the arrow once when it leaves for something laid over it,
    /// which then sets its own.
    @discardableResult
    private func updatePointer(_ event: NSEvent) -> Bool {
        let owned = ownsPointer(event)
        defer { pointerOwned = owned }
        if owned {
            let point = convert(event.locationInWindow, from: nil)
            pointerInsertion = (point, characterIndexForInsertion(at: point))
            // A saved post opens on a click: the pointing hand, as on a link.
            // So do a page's card, a tag, a drawn checkbox and a bullet, heading or callout that folds: they act on a click.
            let acts = post(at: point) != nil || pageCard(at: point) != nil || attribute(.macTag, at: point) != nil || taskBox(at: point) != nil || bulletDot(at: point, foldable: true) != nil || foldArrow(at: point) != nil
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
        leavePlace()
        (textStorage?.delegate as? MacMarkdownStyler)?.tailPaused = true
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        guard window != nil, !isHiddenOrHasHiddenAncestor else { return }
        (textStorage?.delegate as? MacMarkdownStyler)?.tailPaused = false
        layoutColumn()
        goBackToPlaceLeft()
        readingSoon()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { leavePlace() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { endHover() }
        followCaretSoon()
        (textStorage?.delegate as? MacMarkdownStyler)?.tailPaused = window == nil || isHiddenOrHasHiddenAncestor
        if let scrollWatch { NotificationCenter.default.removeObserver(scrollWatch); self.scrollWatch = nil }
        if undoWatch == nil { undoWatch = UndoWatch(self) }
        guard window != nil, let clip = enclosingScrollView?.contentView else { return }
        PageFold.add(self)
        watchTextHeight()
        if columnStale { layoutColumn() }
        goBackToPlaceLeft()
        clip.postsBoundsChangedNotifications = true
        placeEmbedsSoon()
        // TextKit lays the text out as it scrolls into view: the cards follow.
        scrollWatch = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.endHover()
                self?.placeEmbedsSoon(updateTitle: false)
                self?.readingSoon()
                self?.releaseHold()
                self?.releasePlace()
            }
        }
        readingSoon()
    }

    /// Told where the note is being read as it scrolls (the outline's section).
    var onReadingOffset: ((Int) -> Void)? {
        didSet {
            lastReading = nil
            readingSoon()
        }
    }
    private var readingPending = false
    private var lastReading: Int?

    /// Once a frame at most: the paragraph at the view's top third.
    private func readingSoon() {
        guard onReadingOffset != nil, !embedded, !readingPending else { return }
        readingPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.readingPending = false
            guard let report = self.onReadingOffset, self.window != nil, !self.isHiddenOrHasHiddenAncestor,
                  let offset = self.readingOffset, offset != self.lastReading else { return }
            self.lastReading = offset
            report(offset)
        }
    }

    /// Places the cards once the edit or caret move in progress is laid out.
    func placeEmbedsSoon(updateTitle: Bool = true) {
        if updateTitle { needsTitlePlacement = true }
        refreshPrompt()
        guard !placing, !isHiddenOrHasHiddenAncestor else { return }
        placing = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.placing = false
            guard self.window != nil, !self.isHiddenOrHasHiddenAncestor else { return }
            self.settleUnseenLines()
            self.fillPageSoon()
            self.placeEmbeds()
            if self.heldPlace != nil { self.followText() }
            self.tableHandles?.follow()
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
    /// Right after an edit it is still the one from before, and runs past a
    /// note that got shorter: what is left of it is what is on screen.
    var embedRange: NSRange? {
        guard let storage = textStorage, let manager = textLayoutManager, let content = manager.textContentManager else { return nil }
        if embedded { return NSRange(location: 0, length: storage.length) }
        guard let viewport = manager.textViewportLayoutController.viewportRange else { return nil }
        let start = min(content.offset(from: content.documentRange.location, to: viewport.location), storage.length)
        let end = min(content.offset(from: content.documentRange.location, to: viewport.endLocation), storage.length)
        guard start >= 0, start <= end else { return nil }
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
        return embedPlaces(storage, in: viewport)
    }

    private func embedPlaces(_ storage: NSTextStorage, in viewport: NSRange) -> [(place: EmbedPlace, start: Int)] {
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
        placeWideTables()
        placePostRing()
        postWords?.place()
        if embedViews.isEmpty, let styler, !styler.hasEmbedCards { return }
        guard let viewport = embedRange else { return }
        let places = embedPlaces(storage, in: viewport)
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
        lazy var inNote = styler?.blocksInNote(storage) ?? []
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
            write: { [weak self] next in self?.rewriteEmbed(place, with: next) })
        guard let made = makeEmbed?(place.block, actions) else { return nil }
        addSubview(made)
        embedViews[place] = made
        return made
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
        let height = zoomBar == nil && title != nil ? accessory.sectionHeight : 0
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
    /// takes the fence out of the note). Returns the way back, for a notice's
    /// Undo: it finds the block again whatever was typed around it since.
    private func rewriteEmbed(_ place: EmbedPlace, with next: String?) -> (() -> Void)? {
        guard let range = fenceRange(of: place) else { return nil }
        let old = (string as NSString).substring(with: range)
        let new = next.map { $0 + (old.hasSuffix("\n") ? "\n" : "") } ?? ""
        guard new != old, replaceBlock(range, with: new) else { return nil }
        return { [weak self] in
            guard let self, let range = Self.find(new, near: range.location, in: string as NSString), replaceBlock(range, with: old) else {
                MacSession.current?.notify("Couldn’t undo: the note was closed or has changed", failed: true)
                return
            }
        }
    }

    /// Where the block `written` stands now, the one nearest to `start`; for
    /// a block that was taken out, the start of the line there.
    static func find(_ written: String, near start: Int, in text: NSString) -> NSRange? {
        let start = min(start, text.length)
        guard !written.isEmpty else {
            return start == text.length ? NSRange(location: start, length: 0) : NSRange(location: text.paragraphRange(for: NSRange(location: start, length: 0)).location, length: 0)
        }
        let reach = min(start + (written as NSString).length, text.length)
        let before = text.range(of: written, options: .backwards, range: NSRange(location: 0, length: reach))
        let after = text.range(of: written, range: NSRange(location: start, length: text.length - start))
        return [before, after].filter { $0.location != NSNotFound }.min { abs($0.location - start) < abs($1.location - start) }
    }

    /// Writes `new` over whole lines, the caret kept where it was.
    private func replaceBlock(_ range: NSRange, with new: String) -> Bool {
        guard isEditable, let storage = textStorage else { return false }
        breakUndoCoalescing()
        undoManager?.beginUndoGrouping()
        defer { undoManager?.endUndoGrouping() }
        keepingCaret {
            guard shouldChangeText(in: range, replacementString: new) else { return }
            storage.replaceCharacters(in: range, with: new)
            didChangeText()
        }
        placeEmbedsSoon()
        return true
    }

    /// Puts the caret on the fence's first field, which shows it as typed.
    private func editEmbed(_ place: EmbedPlace) {
        start(of: place).map(editEmbed(startingAt:))
    }

    func editEmbed(startingAt start: Int) {
        let isLine = (textStorage?.attribute(.macEmbed, at: start, effectiveRange: nil) as? MacEmbedBlock)?.isLine ?? false
        let text = string as NSString
        let opener = text.paragraphRange(for: NSRange(location: start, length: 0))
        // A fence's caret goes inside it, on the line after its opener; a
        // line's own to its end.
        let at = isLine ? NSMaxRange(MacMarkdownStyler.trimmingNewline(opener, text)) : NSMaxRange(opener)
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
    private var floorHeight: CGFloat {
        guard let scroll = enclosingScrollView else { return minSize.height }
        return max(minSize.height, (scroll as? PageScrollView)?.shownHeight ?? scroll.contentSize.height)
    }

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
            // With no line on screen the page stands under the text's end: it
            // is no taller than the text, or it would stay there, blank.
            guard !embedded, manager.textViewportLayoutController.viewportRange != nil,
                  let shown = enclosingScrollView?.contentView.bounds else { return used }
            return max(used, shown.maxY - textContainerOrigin.y)
        }
        manager.ensureLayout(for: lines)
        guard let height = textEnd(from: lines.location, in: manager) else { return used }
        lastEnd = (height, manager.usageBoundsForTextContainer.maxY)
        return height
    }

    /// Where the text that starts at `start` ends. Each line is taken to stand
    /// under the one before it: after a write, TextKit can leave some in their
    /// old places, far over or under that, though it has laid them out.
    private func textEnd(from start: NSTextLocation, in manager: NSTextLayoutManager) -> CGFloat? {
        let lineHeight = styler?.lineHeight ?? 0
        var end: CGFloat?, nextTop: CGFloat?
        manager.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout, .ensuresExtraLineFragment]) { fragment in
            let frame = fragment.layoutFragmentFrame, top = nextTop ?? frame.minY
            let words = fragment.textLineFragments.last?.typographicBounds.maxY ?? 0
            let bottom = fragment.emptyLastLine(height: lineHeight)?.maxY ?? max(fragment.drawnFrame.maxY - frame.minY, words)
            end = max(end ?? 0, top + bottom)
            nextTop = top + frame.height
            return true
        }
        return end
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
        followText()
    }

    override func textViewportLayoutControllerDidLayout(_ controller: NSTextViewportLayoutController) {
        super.textViewportLayoutControllerDidLayout(controller)
        followMovedLine()
        fillPageSoon()
    }

    private var fillQueued = false

    /// Lays out the page again when the lines on screen do not cover it. After
    /// a change to the text TextKit picks them on guessed heights, and once it
    /// has the real ones the page is empty over or under them until a scroll.
    func fillPageSoon() {
        guard !fillQueued, !embedded, !coversPage || (Self.probeCure > 0 && !linesFollow) else { return }
        fillQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // Each pass corrects the guesses of the one before.
            for _ in 0..<4 where !self.coversPage || (Self.probeCure > 0 && !self.linesFollow) {
                if Self.probeCure > 0, !self.linesFollow { self.probeStraighten() }
                self.textLayoutManager?.textViewportLayoutController.layoutViewport()
            }
            self.fillQueued = false
        }
    }

    /// Throwaway: 0 as it ships, 1 lays the screen out again, 2 forgets the
    /// lines from the screen's first on, 3 the whole note's.
    static var probeCure = 0
    static var probeCures = 0

    private func probeStraighten() {
        guard let layout = textLayoutManager, let shown = layout.textViewportLayoutController.viewportRange else { return }
        Self.probeCures += 1
        switch Self.probeCure {
        case 2: NSTextRange(location: shown.location, end: layout.documentRange.endLocation).map { layout.invalidateLayout(for: $0) }
        case 3: layout.invalidateLayout(for: layout.documentRange)
        default: break
        }
    }

    /// Whether each line on screen stands right under the one before it.
    var linesFollow: Bool {
        guard let layout = textLayoutManager, let shown = layout.textViewportLayoutController.viewportRange else { return true }
        var nextTop: CGFloat?, follow = true
        layout.enumerateTextLayoutFragments(from: shown.location, options: []) { fragment in
            guard fragment.rangeInElement.location.compare(shown.endLocation) == .orderedAscending else { return false }
            let frame = fragment.layoutFragmentFrame
            if let nextTop, abs(frame.minY - nextTop) > 0.5 { follow = false }
            nextTop = frame.maxY
            return follow
        }
        return follow
    }

    /// Whether the lines TextKit last put on screen reach the edges of what is
    /// in sight, or the text's own ends.
    private var coversPage: Bool {
        guard let layout = textLayoutManager, let shown = layout.textViewportLayoutController.viewportRange,
              let first = layout.textLayoutFragment(for: shown.location) else { return true }
        let document = layout.documentRange, seen = visibleRect.offsetBy(dx: 0, dy: -textContainerOrigin.y)
        guard !seen.isEmpty else { return true }
        if shown.location.compare(document.location) != .orderedSame, first.layoutFragmentFrame.minY > seen.minY + 1 { return false }
        guard shown.endLocation.compare(document.endLocation) == .orderedAscending else { return true }
        var end = seen.maxY
        layout.enumerateTextLayoutFragments(from: shown.endLocation, options: .reverse) { last in
            end = last.layoutFragmentFrame.maxY
            return false
        }
        return end >= seen.maxY - 1
    }

    /// The column under the text and the line being read at its place, where
    /// lines were just laid out. The title's room lays out the note's first
    /// ones, far over the screen: TextKit then guesses the lines between
    /// anew, and tells nobody that the text's end moved with them.
    private func followText() {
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
        // The link under the pointer may not be where it was.
        endHover()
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
        if heldPlace?.isWhole != true, (textStorage?.length ?? 0) <= Self.heldLength { heldPlace = placeLeft?.whole ?? readingPlace }
        lastEnd = nil
        container.size = NSSize(width: width, height: container.size.height)
        // Now, before anything lays out the screen where the page stood.
        keepPlace()
    }

    /// The line being read, from the moment the lines wrap again until the
    /// page is scrolled, folded or written on (ReadingPlace.swift).
    var heldPlace: ReadingPlace?
    /// The line being read before the key being carried out changed the text.
    var placeBeforeEdit: ReadingPlace?
    /// The line being read when the page left the screen.
    var placeLeft: ReadingPlace?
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
            h.frame = NSRect(x: side, y: MacTokens.space6, width: width, height: h.sectionHeight)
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
            let height = f.sectionHeight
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
    }

    /// A `[[link]]` or a footnote's number the pointer has rested on for a
    /// moment, with its glyphs in this view. The card itself watches for the
    /// pointer leaving (LinkPeek).
    var onHover: ((Hover, LinkGlyphs) -> Void)?
    /// The characters of the link under the pointer, not its target: the next
    /// link may name the same note.
    private var hovered: NSRange?
    private var hoverTimer: Timer?
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard hoverArea == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        defer { pointerInsertion = nil }
        guard updatePointer(event) else {
            pointerLeft(isOnTable: tableHandles?.holds(pointerHit(event)) == true)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        placeGrip(at: point)
        placeTableHandles(at: point)
        placePictureHandle()
        hoverLogo(at: point)
        if let table = wideTable(at: point) { wideTables?.stage.showBar(of: table) }
        onPointer?(point)
        let link = run(of: .macLink, at: point), under = link ?? run(of: .macFootnote, at: point)
        guard under?.range != hovered else { return }
        endHover()
        guard let under, let name = under.value as? String else { return }
        hovered = under.range
        let target = link == nil ? Hover.footnote(name) : .link(name), glyphs = under.glyphs
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.onHover?(target, glyphs) }
        }
    }

    private func endHover() {
        guard hovered != nil else { return }
        LinkPeek.shared.cancelRead(from: self)
        hoverTimer?.invalidate()
        hoverTimer = nil
        hovered = nil
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        pointerLeft()
    }

    private func pointerLeft(isOnTable: Bool = false) {
        hideGrip()
        if !isOnTable { tableHandles?.hide() }
        placePictureHandle()
        hoverLogo(at: nil)
        onPointer?(nil)
        endHover()
    }

    /// Calls off the hover card due for the link under the pointer.
    func dropHoverCard() { endHover() }

    /// The glyphs under `point` of its link (or of `key`'s run), in view coordinates.
    func linkGlyphs(at point: NSPoint, _ key: NSAttributedString.Key = .macLink) -> LinkGlyphs {
        run(of: key, at: point)?.glyphs ?? LinkGlyphs(pointed: NSRect(origin: point, size: .zero), rows: [])
    }

    /// The first line of `range` in view coordinates.
    func glyphRect(for range: NSRange) -> NSRect? { glyphRects(for: range, first: 1).first }

    /// The lines of `range` in view coordinates, or the first few of them.
    /// `firstRect(forCharacterRange:)` ignores the header-shifted
    /// `textContainerOrigin`, so it lands above the text.
    private func glyphRects(for range: NSRange, first limit: Int = .max) -> [NSRect] {
        let inCells = cellRects(for: range)
        if !inCells.isEmpty { return inCells }
        guard let tlm = textLayoutManager, let content = tlm.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: range.location),
              let end = content.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end) else { return [] }
        var lines: [NSRect] = []
        let origin = textContainerOrigin
        tlm.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
            lines.append(frame.offsetBy(dx: origin.x, dy: origin.y))
            return lines.count < limit
        }
        return lines
    }

    override func mouseDown(with event: NSEvent) {
        let received = CACurrentMediaTime()
        pressedLink = nil
        endHover()
        forceTaken = false
        pressedPost = nil
        let point = convert(event.locationInWindow, from: nil)
        // A click outside the words being edited closes them, and goes on.
        if closePostWords(pressedAt: point) { return }
        if let start = taskBox(at: point) { onToggleTask?(start); return }
        // A click on a bullet with lines under it folds them away or back (Tauri).
        if let start = bulletDot(at: point), !event.modifierFlags.contains(.command), onToggleBullet?(start) == true { return }
        if let start = foldArrow(at: point) { onToggleFold?(start); return }
        if pressPost(event) { return }
        // A click selects a picture whole; a double click opens it large.
        if let hit = picture(at: point) {
            window?.makeFirstResponder(self)
            if event.clickCount >= 2 { onOpenPicture?(hit.source) } else { setSelectedRange(hit.range) }
            return
        }
        // A page's card opens when the press ends on it.
        if let start = pageCard(at: point)?.paragraphStart {
            window?.makeFirstResponder(self)
            pressedPage = start
            return
        }
        // A link opens when the press ends as a click: held harder, it peeks instead (`force`).
        if let target = attribute(.macLink, at: point) as? String, !event.modifierFlags.contains(.option) {
            pressedLink = (target, event.timestamp, received, CACurrentMediaTime())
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
        isDragging = event.clickCount == 1
        defer { (isPressing, isDragging) = (false, false) }
        if pressInCells(event, at: point) { return }
        super.mouseDown(with: event)
    }

    /// AppKit follows a press on the text: the selection is the pointer's.
    private(set) var isPressing = false
    /// The press takes letters, not whole words or lines as after two clicks.
    private var isDragging = false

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
    var pressedLink: (target: String, down: CFTimeInterval, received: CFTimeInterval, hit: CFTimeInterval)?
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
    /// The line made under a post for words, while the caret is on it.
    var openedLine: PostBlock.Opened?
    /// The post whose X logo is under the pointer, by its start.
    var hoveredLogo: Int?
    /// The words of a post, open for editing on its card.
    var postWords: MacPostWords?
    private(set) lazy var postRing = PostRing(frame: .zero)

    /// The attribute under a point, only when the point is on its glyphs.
    func attribute(_ key: NSAttributedString.Key, at point: NSPoint) -> Any? { run(of: key, at: point)?.value }

    /// The characters `key` marks under `point`, all of them. Beside hidden
    /// marks (`[[`, `[^`) TextKit can answer with a place on their far side,
    /// so the runs before and after it are both tried.
    private func run(of key: NSAttributedString.Key, at point: NSPoint) -> (value: Any, range: NSRange, glyphs: LinkGlyphs)? {
        guard let storage = textStorage, storage.length > 0 else { return nil }
        let index = min(insertion(at: point), storage.length)
        var near: [(value: Any, range: NSRange)] = []
        storage.enumerateAttribute(key, in: storage.mutableString.paragraphRange(for: NSRange(location: index, length: 0))) { value, range, stop in
            guard let value else { return }
            if NSMaxRange(range) <= index { near = [(value, range)] } else { near.append((value, range)); stop.pointee = true }
        }
        for (value, range) in near {
            let rows = glyphRects(for: range)
            if let pointed = rows.first(where: { $0.insetBy(dx: -2, dy: -2).contains(point) }) {
                return (value, range, LinkGlyphs(pointed: pointed, rows: rows))
            }
        }
        return nil
    }

    /// The fragment that draws at `point`, and `point` in it.
    func drawnFragment(at point: NSPoint) -> (NSTextLayoutFragment, local: NSPoint)? {
        let container = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        guard let fragment = fragment(at: container) else { return nil }
        let frame = fragment.layoutFragmentFrame
        return (fragment, NSPoint(x: container.x - frame.minX, y: container.y - frame.minY))
    }

    /// The line with a mark or a block that draws at `point`, and `point` in its fragment.
    private func markerFragment(at point: NSPoint) -> (line: MacMarkerFragment, local: NSPoint)? {
        guard let (fragment, local) = drawnFragment(at: point), let line = fragment as? MacMarkerFragment else { return nil }
        return (line, local)
    }

    /// The task line start when `point` is on a drawn checkbox.
    private func taskBox(at point: NSPoint) -> Int? {
        guard let (line, local) = markerFragment(at: point), line.marker?.kind.task != nil,
              line.markerFrame?.insetBy(dx: -6, dy: -6).contains(local) == true else { return nil }
        return line.paragraphStart
    }

    /// The line start of the bullet whose dot is under `point`.
    /// `foldable`: only a bullet with lines under it.
    private func bulletDot(at point: NSPoint, foldable: Bool = false) -> Int? {
        guard let (line, local) = markerFragment(at: point), line.marker?.kind == .bullet, !foldable || line.marker?.foldable == true,
              line.markerFrame?.insetBy(dx: -8, dy: -8).contains(local) == true else { return nil }
        return line.paragraphStart
    }

    /// Folds or opens the bullet starting at a line (true when it had lines under it).
    var onToggleBullet: ((Int) -> Bool)?
    /// Folds or opens the heading, bullet or callout whose first line starts there.
    var onToggleFold: ((Int) -> Void)?
    /// The fold's arrow that swings now, or the last that did.
    var arrowTurn: MacLineTurn?
    /// The task's box ticked now, or the last that was.
    var boxTurn: MacLineTurn?

    // MARK: Markdown keys

    /// Whether an offset sits inside a ``` fence (the styler knows): text
    /// rules for lists and quotes stay out of code.
    var inFence: ((Int) -> Bool)?

    /// One typed replacement, the caret at `caret` after it.
    func type(_ string: String, in range: NSRange, caret: Int) {
        if write(string, over: range) { setSelectedRange(NSRange(location: caret, length: 0)) }
    }

    /// One replacement in the note; false when its delegate refused it.
    @discardableResult
    func write(_ string: String, over range: NSRange) -> Bool {
        guard let storage = textStorage, shouldChangeText(in: range, replacementString: string) else { return false }
        // The text view first puts the caret after `string`, a line too low
        // when that ends with a newline: no reason to forget the opened line.
        let opened = openedLine
        storage.replaceCharacters(in: range, with: string)
        didChangeText()
        openedLine = opened
        return true
    }

    /// A `PostBlock` edit; one that only moves the caret writes nothing.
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
        substitution = nil
        storage.replaceCharacters(in: at, with: landing.text)
        didChangeText()
        setSelectedRange(landing.caret)
    }

    /// Pictures and web copies paste too, not only plain text.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        super.readablePasteboardTypes + [.png, .tiff, .html, .rtf, .fileURL, NSPasteboard.PasteboardType(RichText.markdownType)]
    }

    /// What copy, cut and paste use: the Mac's clipboard. A test gives its
    /// own, so a run never replaces what the person copied.
    var clipboard = NSPasteboard.general

    override func paste(_ sender: Any?) {
        if !pasteAsKore(clipboard) { super.paste(sender) }
        session?.keepInPage()
    }

    /// A copy carries the Markdown (for Kore and Obsidian), HTML for Mail
    /// and Notes, and clean text for Messages, as the iPhone's does. With
    /// nothing selected AppKit's own copy and cut would empty the clipboard.
    override func copy(_ sender: Any?) {
        let selection = selectedRange()
        guard selection.length > 0, let storage = textStorage else { return }
        let text = storage.string as NSString
        let markdown = text.substring(with: selection)
        // Whole blocks copy without their line ids, a page with one of its own (Tauri).
        RichText.copy(session?.blockMode == true ? PageBlocks.copied(markdown, in: text) : markdown, to: clipboard)
    }

    /// Edit > Delete.
    override func delete(_ sender: Any?) {
        if !takeMarks(toDelete: "delete:") { super.delete(sender) }
    }

    override func cut(_ sender: Any?) {
        var selection = selectedRange()
        guard selection.length > 0, isEditable else { return }
        let removal = markRemoval(of: selection)
        if let removal, removal.text.isEmpty { selection = removal.range }
        // What is cut keeps its ids: links to it find it where it is pasted.
        RichText.copy((string as NSString).substring(with: selection), to: clipboard)
        if let removal, !removal.text.isEmpty { return type(removal.text, in: removal.range, caret: removal.caret) }
        if !deleteSelected(selection), !press(.delete(selection)) {
            type("", in: selection, caret: selection.location)
        }
    }

    /// Paste as Tauri pastes (the iPhone's NoteEditor.paste): a picture is
    /// saved to the vault's attachments and embedded; a web address over
    /// selected words links them, alone on an empty line it takes its
    /// site's look (Settings, Links); in code everything is plain text; a
    /// Kore or web copy arrives as its Markdown; more lines pasted into a
    /// list item stay in that item. False leaves the paste to AppKit.
    func pasteAsKore(_ board: NSPasteboard) -> Bool {
        guard let storage = textStorage, isEditable else { return false }
        substitution = nil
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
                let label = LinkText.label(pasted.name)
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
                    if isPost || selection != selectedRange() || !press(.type(markdown)) {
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
            } else if let link = InlineFormat.pastedLink(address, over: selection, in: text) {
                type(link.text, in: selection, caret: link.selection.location)
                return true
            }
        }
        // Kore's own copy (or Obsidian's) brings its Markdown; rich text
        // from Safari, Mail, Notes or Pages arrives as Markdown.
        let own = board.data(RichText.markdownType).map { String(decoding: $0, as: UTF8.self) }
        let copied = own ?? RichText.markdown(from: board) ?? plain, start = BlockOps.pasteStart(selection, in: text)
        // Over whole blocks it takes their place.
        if let copied, WholeLines(selection, in: text) != nil, writeInPlace(copied, over: selection) {
            if own == nil { countPasted(from: start) }
            return true
        }
        if inFence?(selection.location) == true {
            guard let plain else { return false }
            let item = styler?.zoomedItem(in: text).flatMap { selection.location >= NSMaxRange($0.root) ? $0 : nil }
            let nested = plain.replacingOccurrences(of: "\n", with: "\n" + (item?.hang ?? ""))
            type(nested, in: selection, caret: selection.location + (nested as NSString).length)
            return true
        }
        guard var pasted = own.map({ WholeLines.landing($0, at: selection.location, in: text) }) ?? copied else { return false }
        // Lines pasted into a list item stay in that item.
        let line = MacMarkdownStyler.trimmingNewline(text.paragraphRange(for: NSRange(location: selection.location, length: 0)), text)
        var replaced = selection
        if let paste = TypingRules.pasteInItem(pasted, line: text.substring(with: line), caret: selection.location - line.location) {
            pasted = paste.text
            if paste.replacesItem { replaced = line }
        }
        typePasted(pasted, in: replaced)
        // Kore's own copy goes back as it was.
        if own == nil { countPasted(from: start) }
        return true
    }

    /// Makes real items of the numbers written in what was pasted from
    /// `start` to the caret (`BlockOps.pastedNumbers`): a step of Undo of its
    /// own, which gives back the words as they came.
    private func countPasted(from start: Int) {
        guard let counted = BlockOps.pastedNumbers(from: start, to: selectedRange().location, in: string as NSString) else { return }
        breakUndoCoalescing()
        defer { breakUndoCoalescing() }
        // All that one event writes is one step: this ends the paste's. AppKit
        // opens one group an event, and closes the one it finds at its end.
        if let undoManager, undoManager.groupsByEvent, undoManager.groupingLevel == 1 {
            undoManager.endUndoGrouping()
            undoManager.beginUndoGrouping()
        }
        type(counted.edit.replacement, in: counted.edit.range, caret: counted.caret)
    }

    /// Pasted lines at `selection`, the caret after them; a hidden `^id`
    /// stays on the line it names (`ZoomedItem.pasted`).
    private func typePasted(_ pasted: String, in selection: NSRange) {
        if writeInPlace(pasted, over: selection) { return }
        if let edit = ZoomedItem.pasted(pasted, over: selection, in: string as NSString) {
            type(edit.replacement, in: edit.range, caret: edit.caret)
        } else {
            type(pasted, in: selection, caret: selection.location + (pasted as NSString).length)
        }
    }

    /// On an empty line or over whole blocks pasted words go in as typed ones
    /// do, and beside a post the line break between them stays: the lines
    /// around stay put. False anywhere else.
    private func writeInPlace(_ pasted: String, over selection: NSRange) -> Bool {
        if case .edit(let edit) = PostBlock.change(selection, typing: pasted, caret: selection, in: string as NSString) {
            type(edit.text, in: edit.range, caret: edit.caret)
            return true
        }
        return selection == selectedRange() && press(.type(pasted))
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
    /// `[] ` tasks); Backspace right after a substitution undoes it. Over
    /// whole blocks the first of them stays, with what is typed in it.
    override func insertText(_ string: Any, replacementRange: NSRange) {
        defer { flushComposition() }
        let range = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
        if let typed = (string as? String) ?? (string as? NSAttributedString)?.string {
            if changeAtPost(range, typed) || typeBesidePictures(typed, replacementRange: replacementRange) { return }
            endStepAfterPause(replacementRange)
            if range == selectedRange(), press(.type(typed)) { return }
        }
        endTyping(before: replacementRange)
        super.insertText(string, replacementRange: replacementRange)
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

    /// The plain insert: Return's (`press`), and MacPictureBlocks' beside pictures.
    func insertTextIgnoringPictures(_ string: String, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if closesPosts, isEditable, let post = selectedPost { writeUnder(post) }
        // Over whole blocks a composed word goes where a typed one does.
        if replacementRange.location == NSNotFound, self.selectedRange().length > 0 { press(.type("")) }
        else if !hasMarkedText(), let letters = (string as? String) ?? (string as? NSAttributedString)?.string,
                lineToWriteUnder(self.selectedRange(), typing: letters) != nil { press(.enter) }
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
        session?.compositionEnded()
    }

    /// When the last letter was typed (`endStepAfterPause`).
    var lastTyped: CFTimeInterval = 0

    /// What the first ⌘A selected (`selectAll`).
    var takenByAll: NSRange?

    /// The substitution just made, while the caret sits right after it.
    var substitution: NoteKeys.Substitution?

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        var ranges = ranges
        let before = selectedRange()
        if ranges.count == 1, let extending { ranges = [NSValue(range: extending(ranges[0].rangeValue))] }
        if ranges.count == 1, isPressing || arrow != nil { ranges = [NSValue(range: outOfMarker(goneOn(ranges[0].rangeValue)))] }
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
        // A table wider than the page follows the caret, or the end that moved.
        revealCell(at: selectedRange().movedEnd(since: before), isCaret: selectedRange().length == 0)
        keepFixedEnd(from: before)
        if let made = substitution, selectedRange() != NSRange(location: NSMaxRange(made.range), length: 0) { substitution = nil }
        if let openedLine, BlockModel.line(at: selectedRange().location, in: string as NSString).location != openedLine.line { self.openedLine = nil }
        updateSelectedPicture()
        placePostRing()
        followCaretSoon()
    }

    /// The end of the selection that stays when Shift moves the other one
    /// (`ShiftSteps`), where letters were selected from a caret by a key or a
    /// drag. AppKit keeps its own and tells nobody.
    private(set) var fixedEnd: Int?
    /// What a key that extends the selection takes, given what AppKit found.
    var extending: ((NSRange) -> NSRange)?

    private func keepFixedEnd(from before: NSRange) {
        let now = selectedRange(), kept = before.length == 0 ? before.location : fixedEnd
        guard let kept, arrow?.extends == true || isDragging else { return fixedEnd = nil }
        // Marks beside it may have come into the selection, or gone.
        fixedEnd = [now.location, NSMaxRange(now)].first { $0 == kept || seenPlace($0) == seenPlace(kept) }
    }

    override func resignFirstResponder() -> Bool {
        defer { followCaretSoon() }
        ChromeRest.shared.wake(leaving: window)
        return super.resignFirstResponder()
    }

    /// A press beside a post selects it: it is the block the pointer is at. An
    /// arrow goes on past every post in a row, and the caret of a press that
    /// did stood in the room over or under them all, far from the pointer.
    private func outOfPosts(_ range: NSValue) -> NSValue {
        let proposed = range.rangeValue, text = string as NSString
        if isPressing, proposed.length == 0, let post = PostBlock.at(proposed.location, in: text) { return NSValue(range: post.range) }
        return NSValue(range: PostBlock.snap(proposed, previous: selectedRange(), in: text, zoom: styler?.zoom))
    }

    // MARK: Pictures

    /// The embed of the picture selected whole: it wears the accent ring
    /// (set only by MacPictureBlocks as the selection moves).
    var selectedPicture: NSRange?
    /// On the selected picture's right edge while the pointer is over it (MacPictureWidth.swift).
    var pictureHandle: PictureHandle?
    /// Opens a picture large, on its own page (the name as written).
    var onOpenPicture: ((String) -> Void)?

    override func insertNewline(_ sender: Any?) {
        if changeAtPost(selectedRange(), "\n") || openSelectedPicture() || openSelectedPage() || openSelectedSolid() { return }
        leaveMarks()
        if !press(.enter) { super.insertNewline(sender) }
    }

    /// Shift-Return: a new line in the same block, never U+2028 in the file.
    override func insertLineBreak(_ sender: Any?) {
        if changeAtPost(selectedRange(), "\n") { return }
        leaveMarks()
        if !press(.lineBreak) { super.insertNewline(sender) }
    }

    /// A delete key is being carried out, not an edit of the app's own: every
    /// AppKit delete command, back or forward, is named `delete…`.
    private(set) var isDeleting = false

    /// Runs an edit the app makes in place of the delete key being carried out.
    func asOwnEdit(_ edit: () -> Void) {
        whileDeleting(false, edit)
    }

    private func whileDeleting(_ isKey: Bool, _ edit: () -> Void) {
        let wasDeleting = isDeleting
        isDeleting = isKey
        defer { isDeleting = wasDeleting }
        edit()
    }

    override func doCommand(by selector: Selector) {
        let name = NSStringFromSelector(selector), before = selectedRange()
        let extends = name.hasSuffix("AndModifySelection:")
        let start: Int? = switch selector {
        case #selector(moveUp(_:)): before.location
        case #selector(moveDown(_:)): selectedSolid == nil && selectedPicture == nil ? NSMaxRange(before) : before.location
        case #selector(moveUpAndModifySelection(_:)), #selector(moveDownAndModifySelection(_:)): movingEnd
        default: nil
        }
        let column = start.flatMap(columnForArrows)
        arrowColumn = nil
        arrow = Arrow(name, from: before, column: column, isRightToLeft: isRightToLeft(at: before.location))
        defer { arrow = nil }
        if takeMarks(toDelete: name) { return }
        whileDeleting(name.hasPrefix("delete")) { super.doCommand(by: selector) }
        goOnPastPages(from: before)
        keepColumnInTable(from: before)
        if name.hasPrefix("move"), selectedRange() != before { keepRoom(around: extends ? movingEnd ?? selectedRange().location : selectedRange().location) }
        if let column { arrowColumn = (extends ? movingEnd ?? selectedRange().location : selectedRange().location, column) }
    }

    /// A key that moves the caret is being carried out: up and down keep
    /// `column`, and with Shift it `extends` the selection.
    struct Arrow {
        /// The selection it found.
        let start: NSRange
        let column: CGFloat?
        let extends: Bool
        let isForward: Bool
        /// A letter, a word or a row, not to the end of something.
        let isStep: Bool
    }
    private(set) var arrow: Arrow?

    /// The column the last arrow up or down kept, and where it left the caret.
    var arrowColumn: (caret: Int, x: CGFloat)?

    /// Backspace after a picture, a page's card or a post selects it first; a
    /// second one deletes it. What any other takes is `NoteKeys`, asked by the
    /// session as AppKit names the range (`shouldChangeTextIn`).
    override func deleteBackward(_ sender: Any?) {
        let selection = selectedRange()
        if selection.length > 0 {
            if deleteSelected(selection) { return }
        } else if substitution != nil {
            if press(.delete(NSRange(location: selection.location - 1, length: 1))) { return }
        } else if picturesAreBlocks, let atom = ImageAtoms.backspace(at: selection.location, in: string as NSString) {
            return setSelectedRange(atom)
        } else if let end = codeEndOverCaret {
            return setSelectedRange(NSRange(location: end, length: 0))
        } else if selectPageBeside(forward: false) || selectPostBeside(forward: false) || selectSolidBeside(forward: false) {
            return
        }
        deletePlainly()
    }

    /// Backspace as AppKit names its range, for `NoteKeys` to say what goes.
    func deletePlainly() {
        whileDeleting(true) { super.deleteBackward(nil) }
    }

    /// A selected post or blocks go whole; true when they did.
    private func deleteSelected(_ selection: NSRange) -> Bool {
        changeAtPost(selection, "") || session?.removeSelectedBlocks() == true
    }

    /// Delete before a picture, a page's card or a post selects it, as Backspace after one.
    override func deleteForward(_ sender: Any?) {
        let selection = selectedRange()
        if selection.length == 0, picturesAreBlocks, let atom = ImageAtoms.forwardDelete(at: selection.location, in: string as NSString) { return setSelectedRange(atom) }
        if selection.length > 0 ? deleteSelected(selection) : selectPageBeside(forward: true) || selectPostBeside(forward: true) || selectSolidBeside(forward: true) { return }
        whileDeleting(true) { super.deleteForward(sender) }
    }

    override func insertTab(_ sender: Any?) {
        if !nestPost(by: 1), !press(.tab) { super.insertTab(sender) }
    }

    override func insertBacktab(_ sender: Any?) {
        if !nestPost(by: -1), !press(.backtab) { super.insertBacktab(sender) }
    }

    /// The words selected take a mark, or lose it (⌘B, ⌘I, ⌘⇧X, ⌘E, ⌘⇧H), and
    /// so does the word the caret is in. Beside words the next ones typed do.
    func mark(_ kind: InlineFormat) {
        let selection = selectedRange(), mark = kind.rawValue
        guard selection.length == 0 else {
            return apply(kind.toggle(in: string as NSString, selection: selection, open: styler?.openPages ?? .init()))
        }
        if stepOut(of: mark) { return }
        if let word = InlineFormat.word(in: string as NSString, around: selection.location) {
            return apply(kind.toggle(in: string as NSString, selection: word, keeping: selection, open: styler?.openPages ?? .init()))
        }
        insertText(mark + mark, replacementRange: selection)
        selectBeforeCaret(0, skipping: mark.count)
    }

    /// An edit of the words selected, one step of Undo; a beep where there is none to make.
    func apply(_ edit: InlineFormat.Edit?) {
        guard let edit, !hasMarkedText() else { return NSSound.beep() }
        breakUndoCoalescing()
        asOwnEdit {
            if write(edit.text, over: edit.range) { setSelectedRange(edit.selection) }
        }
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
            case "b": mark(.bold); return true
            case "i": mark(.italic); return true
            case "e": mark(.code); return true
            case "k" where selectedRange().length > 0: if onLinkMenu?() == true { return true }
            case "\r": toggleTaskAtCaret(); return true
            default: break
            }
        } else if flags == [.command, .option], key == "[" || key == "]" {
            // ⌥⌘[ folds the heading's section, ⌥⌘] opens it (heading-fold-plugin).
            onFold?(key == "]")
            return true
        } else if flags.subtracting(.shift) == [.command, .option], key == "=" || key == "+" || key == "-", stepPicture(wider: key != "-") {
            // ⌥⌘+ and ⌥⌘- take the selected picture to its next width.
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
            case "x": mark(.strike); return true
            case "h": mark(.highlight); return true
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
        guard !inner.contains(where: \.isNewline) else { return NSSound.beep() }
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
    /// ⌥⇧↑ / ⌥⇧↓: swaps the caret's block with its sibling above (true) or below.
    var onMoveBlock: ((Bool) -> Bool)?
    /// ⌘⇧D: the caret's block again under itself.
    var onDuplicateBlock: (() -> Void)?
    /// The block line a pointer at a point shows the grip for (BlockHandle).
    var onGripLine: ((NSPoint) -> NSRange?)?
    /// A block from another note's grip, as it lands here (BlockDragOut).
    var onLandBlock: ((String, any NSDraggingInfo) -> String)?
    /// The words an empty note shows (MacNoteTextView+Prompt).
    var prompt = "" {
        didSet { setAccessibilityPlaceholderValue(prompt.isEmpty ? nil : prompt) }
    }
    var promptAttributes: () -> [NSAttributedString.Key: Any] = { [:] }
    var promptShown = false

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
        drawPrompt()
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
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        // Typing hides the grip until the pointer moves again.
        hideGrip()
        tableHandles?.hide()
        if flags == [.option, .shift, .command], event.keyCode == 123 || event.keyCode == 124, let isMoved = session?.moveTableColumn(left: event.keyCode == 123) {
            if !isMoved { NSSound.beep() }
            return
        }
        if flags == [.option, .shift], event.keyCode == 126 || event.keyCode == 125, let move = onMoveBlock {
            if !move(event.keyCode == 126) { NSSound.beep() }
            return
        }
        // A key that changes the text is timed until its change is drawn.
        let (started, length) = (DispatchTime.now().uptimeNanoseconds, textStorage?.length)
        super.keyDown(with: event)
        session?.keepInPage()
        guard textStorage?.length != length else { return }
        ChromeRest.shared.typed(at: event.timestamp, in: window)
        SpeedRecorder.shared.began("keystroke")
        ActionSignpost.afterCommit { Perf.shared.record("keystroke", ms: Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        // A right-click on a task's box picks its state.
        let point = convert(event.locationInWindow, from: nil)
        if let start = taskBox(at: point), let states = taskMenu(lineStart: start) { return states }
        // One on a saved post has the post's verbs, the post selected.
        postWords?.finish()
        if isEditable, let post = post(at: point) {
            placeGrip(at: point)
            selectPost(at: post.range.location)
            if let verbs = session?.blockMenu(at: post.range.location)?.menu { return verbs }
        }
        if let looks = linkLookMenu(at: point) { return looks }
        let menu = super.menu(for: event) ?? NSMenu()
        let table = session?.tableActions(at: characterIndexForInsertion(at: point)) ?? []
        if !table.isEmpty, let item = NSMenu([.submenu("Table", icon: "TableView", table)]).items.first {
            item.menu?.removeItem(item)
            menu.insertItem(.separator(), at: 0)
            menu.insertItem(item, at: 0)
        }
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
        let item = NoteLine.onPage(raw).listItem
        if item?.kind == .task {
            onToggleTask?(line.location)
            return
        }
        let lead = raw.prefix { $0 == " " || $0 == "\t" }
        let rest = raw.dropFirst(lead.count)
        let body = item.map { (raw as NSString).substring(from: NSMaxRange($0.marker)) } ?? String(rest)
        let replaced = "\(lead)- [ ] \(body)"
        let r = MacMarkdownStyler.trimmingNewline(line, text)
        insertText(replaced, replacementRange: r)
    }
}

/// A line kept in the file and out of sight. Its words are drawn with no size,
/// but the red line under one marked as misspelt before it was hidden stayed
/// on the page as a dot.
final class MacUnseenFragment: NSTextLayoutFragment {
    override func draw(at point: CGPoint, in context: CGContext) {}
}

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
