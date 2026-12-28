import AppKit

/// A page inside the note as its card (page-block-plugin's cardElement and
/// index.css `.kore-page-card`): the page in miniature in the bullet column,
/// its title with the arrow that opens it where it is, and the first lines of
/// what it says. Open, those lines follow it and only the rest stays, where it
/// stood. Its places are worked out once, when the line is styled;
/// `MacPageFragment` draws it over the page's hidden lines.
final class MacPageCard: NSObject {
    let title: String
    /// The page is open where it is; nil with nothing in it to open.
    let isOpen: Bool?
    /// Where the card's text column starts: the depth the page sits at.
    let indent: CGFloat
    /// The room the card takes in the page, its margins included.
    let height: CGFloat

    private let rows: [PageBlocks.Row]
    private let width: CGFloat
    private let listStep: CGFloat, sheetHeight: CGFloat
    private let heading: NSAttributedString
    private let headingHeight: CGFloat, headingWidth: CGFloat
    /// The arrow after the title's last word, from the title's corner.
    private let arrow: CGRect?
    /// How far in the title starts: words from the right have their arrow on the left.
    private let headingLead: CGFloat

    /// The margins, the bleed on both sides, the padding.
    private static let above: CGFloat = 2, below = MacTokens.space2, bleed = MacTokens.space2
    static let inset: CGFloat = 6
    /// Between the sheet and the words.
    static let gap = MacTokens.space2
    /// From an open page's title to what is in it. (Between two of the
    /// tokens, as the card was drawn.)
    private static let lead: CGFloat = 10
    /// Sets the titles, for their place on the page and to draw them: the
    /// arrow is where the last word ends.
    private static let setter = ParagraphSetter()
    /// One line of the title.
    static var titleHeight: CGFloat { MacMarkdownStyler.bodySize * 1.3 }

    /// `listStep` is a list level's width: the miniature fills the bullet column.
    init(page: PageBlocks.Page, in text: NSString, fences: [NSRange], column: CGFloat, indent: CGFloat, listStep: CGFloat) {
        let name = EmbedSyntax.pageTitle(text.substring(with: ImageAtoms.content(of: page.line, in: text)))
        title = name.isEmpty ? PageBlocks.untitled : name
        rows = PageBlocks.rows(of: page, in: text, fences: fences)
        isOpen = page.body.length > 0 ? page.isOpen : nil
        self.indent = indent
        self.listStep = listStep
        sheetHeight = listStep * 1.4
        width = max(0, column - indent - listStep - Self.gap)
        let isRightToLeft = NoteLine(page.line, in: text).isRightToLeft
        heading = Self.words(title, MacAppearance.noteFont(MacMarkdownStyler.bodySize, .semibold), .text, lineHeight: Self.titleHeight, wraps: true, isRightToLeft: isRightToLeft)
        // Every line of the title leaves the arrow its room: it never stands alone on one.
        let size = MacBlock.iconWidth, room = isOpen == nil ? 0 : MacTokens.space2 + size
        headingWidth = max(size, width - room)
        headingLead = isRightToLeft ? room : 0
        let lines = Self.setter.paragraphs(of: heading, width: headingWidth).flatMap { $0.fragment.textLineFragments }
        headingHeight = CGFloat(max(1, lines.count)) * Self.titleHeight
        if let last = lines.last, isOpen != nil {
            let end = headingLead + last.lastWordEnd
            arrow = CGRect(x: isRightToLeft ? end - MacTokens.space2 - size : end + MacTokens.space2,
                           y: headingHeight - (Self.titleHeight + size) / 2, width: size, height: size)
        } else {
            arrow = nil
        }
        let excerpt = CGFloat(min(max(rows.count, 1), PageBlocks.excerptRows)) * (Self.rowHeight + 1) - 1
        height = isOpen == true ? ceil(Self.above + Self.inset + headingHeight + Self.lead)
            : ceil(Self.above + Self.inset + max(2 + sheetHeight, headingHeight + 2 + excerpt) + Self.inset + Self.below)
    }

    /// The card's box: the note's column with the bleed on each side. Open, it
    /// is the title's.
    func box(at origin: CGPoint) -> CGRect {
        CGRect(x: origin.x + indent - Self.bleed, y: origin.y + Self.above,
               width: listStep + Self.gap + width + 2 * Self.bleed,
               height: isOpen == true ? 2 * Self.inset + headingHeight : height - Self.above - Self.below)
    }

    /// The page in miniature: under an open page's title it reaches down
    /// beside the first line, clear of its words.
    func sheet(at origin: CGPoint) -> CGRect {
        CGRect(x: origin.x + indent, y: origin.y + Self.above + Self.inset + 2, width: listStep, height: sheetHeight)
    }

    /// The title's corner.
    private func corner(at origin: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + indent + listStep + Self.gap, y: origin.y + Self.above + Self.inset)
    }

    func arrow(at origin: CGPoint) -> CGRect? {
        let corner = corner(at: origin)
        return arrow?.offsetBy(dx: corner.x, dy: corner.y)
    }

    /// The card as VoiceOver finds it: up to its arrow, a button of its own.
    /// Two elements on one spot, and its pointer may name either.
    func link(at origin: CGPoint) -> CGRect {
        var link = box(at: origin)
        guard let arrow = arrow(at: origin)?.insetBy(dx: -MacTokens.space1, dy: 0) else { return link }
        if headingLead > 0 {
            link.size.width = link.maxX - arrow.maxX
            link.origin.x = arrow.maxX
        } else {
            link.size.width = arrow.minX - link.minX
        }
        return link
    }

    // MARK: Type

    /// The excerpt's type size and its line.
    private static var excerptSize: CGFloat { MacMarkdownStyler.bodySize * 0.8125 }
    private static var rowHeight: CGFloat { excerptSize * 1.4 }

    /// `text` on lines of `lineHeight`, its letters in their middle (CSS's
    /// leading; TextKit leaves all of it above them).
    private static func words(_ text: String, _ font: NSFont, _ ink: MacTokens.Ink, lineHeight: CGFloat, wraps: Bool = false, isRightToLeft: Bool = false) -> NSAttributedString {
        let shape = NSMutableParagraphStyle()
        shape.minimumLineHeight = lineHeight; shape.maximumLineHeight = lineHeight
        shape.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        if isRightToLeft { shape.baseWritingDirection = .rightToLeft }
        let spare = lineHeight - (font.ascender - font.descender)
        return NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: MacTokens.ns(ink), .paragraphStyle: shape, .baselineOffset: max(0, spare / 2),
        ])
    }

    // MARK: Drawing (a flipped context, the card's top-left at `origin`)

    func draw(at origin: CGPoint, pressed: Bool, in context: CGContext) {
        let box = box(at: origin)
        if pressed {
            MacTokens.ns(.surfaceActive).setFill()
            NSBezierPath(roundedRect: box, xRadius: MacTokens.radiusXl, yRadius: MacTokens.radiusXl).fill()
        }
        drawSheet(in: sheet(at: origin))
        let corner = corner(at: origin)
        for (_, fragment) in Self.setter.paragraphs(of: heading, width: headingWidth) {
            let frame = fragment.layoutFragmentFrame
            fragment.draw(at: CGPoint(x: corner.x + headingLead + frame.minX, y: corner.y + frame.minY), in: context)
        }
        if isOpen != true { drawExcerpt(at: CGPoint(x: corner.x, y: corner.y + headingHeight + 2)) }
    }

    /// The note's ink at a share of its strength (`color-mix(… N%, transparent)`).
    private static func ink(_ share: CGFloat, _ name: MacTokens.Ink = .text) -> NSColor { MacTokens.ns(name).withAlphaComponent(share) }

    /// The page in miniature: a sheet with one short row per block.
    private func drawSheet(in frame: CGRect) {
        let sheet = NSBezierPath(roundedRect: frame, xRadius: 6, yRadius: 6)
        NSGraphicsContext.saveGraphicsState()
        let shade = NSShadow()
        shade.shadowColor = Self.ink(0.06)
        shade.shadowBlurRadius = 2
        shade.shadowOffset = NSSize(width: 0, height: -1)
        shade.set()
        MacTokens.ns(.surfaceApp).setFill()
        sheet.fill()
        NSGraphicsContext.restoreGraphicsState()
        Self.ink(0.04).setFill()
        sheet.fill()
        Self.ink(0.12).setStroke()
        NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: 5.5, yRadius: 5.5).stroke()

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        sheet.addClip()
        let inner = frame.insetBy(dx: 4, dy: 5)
        var y = inner.minY
        for row in rows {
            let isHeading = row.kind == .heading
            let lead = CGFloat(min(row.depth, 2)) * 3 + (isHeading || row.kind == .text ? 0 : 4)
            let bar = CGRect(x: inner.minX + lead, y: y, width: max(0, inner.width - lead) * row.width, height: isHeading ? 3 : 2)
            Self.ink(isHeading ? 0.55 : 0.28).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 1, yRadius: 1).fill()
            drawTick(row.kind, beside: bar)
            y = bar.maxY + (isHeading ? 1 : 0) + 3
        }
    }

    /// A miniature row's own mark: a dot, a numeral's stroke, a box, a sheet.
    private func drawTick(_ kind: PageBlocks.Row.Kind, beside bar: CGRect) {
        func mark(_ x: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: bar.minX + x, y: bar.midY - height / 2, width: width, height: height)
        }
        func ring(_ path: NSBezierPath) {
            path.lineWidth = 0.75
            Self.ink(0.55).setStroke()
            path.stroke()
        }
        switch kind {
        case .heading, .text, .quote: break
        case .bullet:
            Self.ink(0.45).setFill()
            NSBezierPath(ovalIn: mark(-4, 2, 2)).fill()
        case .ordered:
            Self.ink(0.45).setFill()
            NSBezierPath(roundedRect: mark(-3.5, 1, 3.5), xRadius: 0.5, yRadius: 0.5).fill()
        case .task, .done:
            let box = mark(-4.5, 3, 3)
            if kind == .done { Self.ink(0.45).setFill(); NSBezierPath(ovalIn: box).fill() }
            ring(NSBezierPath(ovalIn: box.insetBy(dx: 0.375, dy: 0.375)))
        case .page:
            ring(NSBezierPath(roundedRect: mark(-4, 2.5, 3.5).insetBy(dx: 0.375, dy: 0.375), xRadius: 0.5, yRadius: 0.5))
        }
    }

    /// The page's first blocks as they read inside it, one line each; they
    /// fade out when the page says more.
    private func drawExcerpt(at origin: CGPoint) {
        let size = Self.excerptSize
        guard !rows.isEmpty else {
            let empty = Self.words("Empty page", MacAppearance.noteItalic(size), .textMuted, lineHeight: Self.rowHeight)
            return empty.draw(with: CGRect(x: origin.x, y: origin.y, width: width, height: Self.rowHeight), options: [.usesLineFragmentOrigin])
        }
        let context = NSGraphicsContext.current?.cgContext
        let area = CGRect(x: origin.x, y: origin.y, width: width, height: CGFloat(PageBlocks.excerptRows) * (Self.rowHeight + 1) - 1)
        let fades = rows.count > PageBlocks.excerptRows
        if fades { context?.beginTransparencyLayer(in: area, auxiliaryInfo: nil) }
        var number = 0
        var y = origin.y
        for row in rows.prefix(PageBlocks.excerptRows) {
            number = row.kind == .ordered ? number + 1 : 0
            drawRow(row, number: number, at: CGPoint(x: origin.x + CGFloat(min(row.depth, 3)) * 0.875 * size, y: y), end: origin.x + width)
            y += Self.rowHeight + 1
        }
        guard fades, let context else { return }
        context.setBlendMode(.destinationIn)
        let stops = [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0)] as CFArray
        if let fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(), colors: stops, locations: [0.55, 1]) {
            context.drawLinearGradient(fade, start: CGPoint(x: 0, y: area.minY), end: CGPoint(x: 0, y: area.maxY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        context.endTransparencyLayer()
    }

    private func drawRow(_ row: PageBlocks.Row, number: Int, at origin: CGPoint, end: CGFloat) {
        let size = Self.excerptSize
        /// The width of a list line's mark, and the middle of the line.
        let column = 0.875 * size, middle = origin.y + 0.7 * size
        func mark(_ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: origin.x + (column - width) / 2, y: middle - height / 2, width: width, height: height)
        }
        var lead = column + 0.25 * size
        switch row.kind {
        case .heading, .text: lead = 0
        case .bullet:
            Self.ink(0.6, .textMuted).setFill()
            NSBezierPath(ovalIn: mark(4, 4)).fill()
        case .page:
            Self.ink(0.6, .textMuted).setStroke()
            NSBezierPath(roundedRect: CGRect(x: origin.x + column / 2 - 2, y: middle - 4, width: 6, height: 8).insetBy(dx: 0.5, dy: 0.5), xRadius: 1, yRadius: 1).stroke()
        case .task, .done:
            let ring = NSBezierPath(ovalIn: mark(10, 10).insetBy(dx: 0.5, dy: 0.5))
            Self.ink(0.7, .textMuted).set()
            if row.kind == .done { ring.fill() }
            ring.stroke()
        case .ordered:
            let label = Self.words("\(number).", .monospacedDigitSystemFont(ofSize: size, weight: .regular), .textMuted, lineHeight: Self.rowHeight)
            label.draw(with: CGRect(x: origin.x + column - ceil(label.size().width), y: origin.y, width: ceil(label.size().width), height: Self.rowHeight), options: [.usesLineFragmentOrigin])
        case .quote: lead = 0.5 * size
        }
        let font = switch row.kind {
        case .heading: MacAppearance.noteFont(size, .medium)
        case .quote: MacAppearance.noteItalic(size)
        default: MacAppearance.noteFont(size)
        }
        let words = NSMutableAttributedString(attributedString: Self.words(row.text, font, .textMuted, lineHeight: Self.rowHeight))
        if row.kind == .done { words.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: words.length)) }
        words.draw(with: CGRect(x: origin.x + lead, y: origin.y, width: max(0, end - origin.x - lead), height: Self.rowHeight),
                   options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// A page's own line, drawn as its card.
final class MacPageFragment: NSTextLayoutFragment, MacFoldingLine {
    var card: MacPageCard?
    weak var host: NSTextView?

    /// Where the card's lines start, in this fragment.
    private var margin: CGFloat { (host?.textContainer?.lineFragmentPadding ?? 0) - layoutFragmentFrame.minX }

    /// The card's box in this fragment's coordinates.
    var box: CGRect? { card?.box(at: CGPoint(x: margin, y: 0)) }

    /// The box without its arrow, in this fragment's coordinates.
    var link: CGRect? { card?.link(at: CGPoint(x: margin, y: 0)) }

    /// The first row of its title, in this fragment's coordinates.
    var titleRow: CGRect? { box.map { CGRect(x: $0.minX, y: $0.minY + MacPageCard.inset, width: $0.width, height: MacPageCard.titleHeight) } }

    var isShut: Bool? { card?.isOpen.map { !$0 } }
    var foldName: String { "page" }
    var arrowFrame: CGRect? { card?.arrow(at: CGPoint(x: margin, y: 0)) }
    var arrowInk: MacTokens.Ink { .textSecondary }

    override var renderingSurfaceBounds: CGRect {
        let frame = CGRect(origin: .zero, size: layoutFragmentFrame.size)
        guard let card, let box else { return frame }
        // The sheet's shadow reaches a little out of it.
        return frame.union(box.insetBy(dx: -1, dy: -1)).union(card.sheet(at: CGPoint(x: margin, y: 0)).insetBy(dx: -3, dy: -3))
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        guard let card else { return }
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.current = previous }
        let pressed = (host as? MacNoteTextView).map { $0.pressedPage != nil && $0.pressedPage == paragraphStart } ?? false
        (host?.effectiveAppearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            card.draw(at: CGPoint(x: point.x + margin, y: point.y), pressed: pressed, in: context)
        }
        drawArrow(at: point, in: context, host: host)
    }
}
