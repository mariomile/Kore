import AppKit

/// What a card or a row draws, measured for one width: words, icons and tones, each
/// in its place. Drawn by AppKit in one pass, because SwiftUI built every line
/// of a card as a view of its own, again each time the card scrolled in: about
/// 30 ms a card on the bench's Mac, many frames for one row of cards.
/// Places count from the top left; inks are resolved as they are drawn.
@MainActor struct CardDrawing {
    private indirect enum Piece {
        case words(NSAttributedString, CGRect)
        /// A one-colour image of the app, by its asset's name.
        case icon(String, NSColor, CGRect)
        /// A circle's line, inside its box.
        case ring(NSColor, CGRect, line: CGFloat)
        case state(NoteMarks.TaskState, CGRect)
        case tone(NSColor, CGRect, radius: CGFloat)
        /// An X post's face, round; the letter stands in until it is read.
        case face(CardFile?, letter: NSAttributedString, CGRect)
        /// The top of a taller drawing, fading into the card.
        case cut(CardDrawing, CGRect)
    }

    private var pieces: [Piece] = []
    private(set) var height: CGFloat = 0
    /// The links whose page has not told its title yet: such a drawing is not kept.
    private(set) var links: Set<String> = []
    private(set) var faces: [CardFile] = []

    static let fade: CGFloat = 36
    private static let lineGap: CGFloat = 2

    // MARK: Building

    /// The start of a note as it reads.
    static func words(of look: NoteLook, width: CGFloat) -> CardDrawing {
        var drawing = CardDrawing()
        for (index, block) in look.preview.blocks.enumerated() {
            if index > 0 { drawing.height += 6 }
            drawing.add(block, look: look, width: width)
        }
        return drawing
    }

    mutating func space(_ points: CGFloat) { height += points }

    /// Lines of words at `x`, as many as they need; they take their height.
    mutating func addLines(_ words: NSAttributedString, x: CGFloat = 0, width: CGFloat) {
        let tall = Self.height(of: words, width: width)
        pieces.append(.words(words, CGRect(x: x, y: height, width: width, height: tall)))
        height += tall
    }

    /// Words, an icon or a tone at a place of its own.
    mutating func place(_ words: NSAttributedString, in rect: CGRect) { pieces.append(.words(words, rect)) }
    mutating func place(icon: String, _ ink: MacTokens.Ink, in rect: CGRect) { place(icon: icon, MacTokens.ns(ink), in: rect) }
    mutating func place(icon: String, _ ink: NSColor, in rect: CGRect) { place(logo: KoreIcon.asset(icon, size: rect.width), ink, in: rect) }
    mutating func place(logo: String, _ ink: NSColor, in rect: CGRect) { pieces.append(.icon(logo, ink, rect)) }
    mutating func place(ring: NSColor, line: CGFloat, in rect: CGRect) { pieces.append(.ring(ring, rect, line: line)) }
    /// A mark an agent leaves in a task's box.
    mutating func place(state: NoteMarks.TaskState, in rect: CGRect) { pieces.append(.state(state, rect)) }
    mutating func place(tone: NSColor, in rect: CGRect, radius: CGFloat) { pieces.append(.tone(tone, rect, radius: radius)) }

    /// `other` at `x`, whole up to `limit` and faded out where it is cut.
    mutating func add(_ other: CardDrawing, x: CGFloat, width: CGFloat, limit: CGFloat) {
        let shown = min(other.height, limit)
        pieces.append(.cut(other, CGRect(x: x, y: height, width: width, height: shown)))
        height += shown
        links.formUnion(other.links)
        faces += other.faces
    }

    private mutating func add(_ block: CardPreview.Block, look: NoteLook, width: CGFloat) {
        switch block {
        case let .heading(text): addLines(Self.line(text, weight: .semibold, ink: .text), width: width)
        case let .paragraph(text): addLines(Self.line(text), width: width)
        // Set in, as in the note.
        case let .quote(text): addLines(Self.line(text), x: MacTokens.space3, width: width - MacTokens.space3)
        case let .bullet(text):
            let dot = Self.plain("•", MacTokens.textXs, ink: .textMuted), taken = Self.width(of: dot)
            place(dot, in: CGRect(x: 0, y: height, width: taken, height: Self.lineHeight(MacTokens.textXs)))
            addLines(Self.line(text), x: taken + 6, width: width - taken - 6)
        case let .task(text, done):
            // Its middle half a cap height above the first baseline (`onFirstTextLine`).
            let font = MacTokens.scaledInter(MacTokens.textXs), side: CGFloat = 13
            place(icon: done ? "CheckCircle" : "Circle", done ? .accent : .textMuted,
                  in: CGRect(x: 0, y: height + font.ascender - font.capHeight / 2 - side / 2, width: side, height: side))
            addLines(Self.line(text, struck: done), x: side + 6, width: width - side - 6)
        case let .table(rows): add(table: rows, width: width)
        case let .post(name, handle, date, avatar, words):
            onTile(width: width) { $0.add(postBy: name, handle: handle, date: date, face: avatar.flatMap { look.avatars[$0] }, words: words, width: $1) }
        case let .link(url): onTile(width: width) { $0.add(link: url, isPrivate: look.preview.isPrivate, width: $1) }
        }
    }

    /// What `build` adds, inset 10 on a quiet tile. It draws from the tile's
    /// own corner and is told the width it has.
    private mutating func onTile(width: CGFloat, _ build: (inout CardDrawing, CGFloat) -> Void) {
        let inset: CGFloat = 10
        var inner = CardDrawing()
        build(&inner, width - 2 * inset)
        place(tone: MacTokens.ns(.surfaceHover), in: CGRect(x: 0, y: height, width: width, height: inner.height + 2 * inset), radius: CardStyle.radius)
        height += inset
        add(inner, x: inset, width: width - 2 * inset, limit: .infinity)
        height += inset
    }

    /// A table: at most three columns and four rows, one line each.
    private mutating func add(table rows: [[String]], width: CGFloat) {
        let shown = rows.prefix(4).map { Array($0.prefix(3)) }
        let columns = max(1, shown.map(\.count).max() ?? 0), gap = MacTokens.space2
        let tall = Self.lineHeight(MacTokens.text2xs)
        onTile(width: width) { tile, width in
            let column = (width - gap * CGFloat(columns - 1)) / CGFloat(columns)
            for (index, row) in shown.enumerated() {
                if index > 0 { tile.space(6) }
                for (place, cell) in row.enumerated() {
                    let words = CardWords.shared.drawn(cell, size: MacTokens.text2xs, weight: index == 0 ? .medium : .regular,
                                                       ink: index == 0 ? .textSecondary : .text, style: Self.oneLine)
                    tile.place(words, in: CGRect(x: CGFloat(place) * (column + gap), y: tile.height, width: column, height: tall))
                }
                tile.space(tall)
            }
        }
    }

    /// A saved X post: its author, then its words.
    private mutating func add(postBy name: String, handle: String, date: String, face: CardFile?, words: [String], width: CGFloat) {
        let side: CGFloat = 24, tall = Self.lineHeight(MacTokens.text2xs), head = max(side, 2 * tall)
        let letter = Self.plain((name.isEmpty ? handle : name).prefix(1).uppercased(), MacTokens.text2xs, .semibold, ink: .textSecondary)
        pieces.append(.face(face, letter: letter, CGRect(x: 0, y: height + (head - side) / 2, width: side, height: side)))
        if let face { faces.append(face) }
        let x = side + MacTokens.space2, top = height + (head - 2 * tall) / 2
        place(Self.plain(name, MacTokens.text2xs, .semibold, ink: .text), in: CGRect(x: x, y: top, width: width - x, height: tall))
        let about = [handle.isEmpty ? "" : "@" + handle, date].filter { !$0.isEmpty }.joined(separator: " · ")
        place(Self.plain(about, MacTokens.text2xs, ink: .textSecondary), in: CGRect(x: x, y: top + tall, width: width - x, height: tall))
        height += head
        for line in words.prefix(4) {
            space(6)
            addLines(Self.line(line, ink: .text), width: width)
        }
    }

    /// A bare link: its page's title and site once fetched, else its address
    /// (always, in a private note). One line, so a title that arrives never
    /// moves the grid.
    private mutating func add(link url: String, isPrivate: Bool, width: CGFloat) {
        let preview = isPrivate ? nil : LinkPreviews.shared.preview(url)
        if !isPrivate, preview == nil { links.insert(url) }
        let address = url.replacingOccurrences(of: #"^https?://(www\.)?"#, with: "", options: .regularExpression)
        let site = preview.flatMap { $0.site.isEmpty ? nil : $0.site } ?? String(address.prefix { $0 != "/" })
        let tall = Self.lineHeight(MacTokens.text2xs), side: CGFloat = 12
        place(Self.plain(preview?.title ?? address, MacTokens.text2xs, .semibold, ink: .text), in: CGRect(x: 0, y: height, width: width, height: tall))
        height += tall + 2
        place(icon: "Link", .textSecondary, in: CGRect(x: 0, y: height + (tall - side) / 2, width: side, height: side))
        place(Self.plain(site, MacTokens.text2xs, ink: .textSecondary), in: CGRect(x: side + 4, y: height, width: width - side - 4, height: tall))
        height += tall
    }

    // MARK: Words

    static let oneLine: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()
    private static let wrapped: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineGap
        return style
    }()
    private static let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]

    /// A line of a note, its marks read.
    static func line(_ text: String, weight: MacTokens.Weight = .regular, ink: MacTokens.Ink = .textSecondary, struck: Bool = false) -> NSAttributedString {
        let words = CardWords.shared.drawn(text, size: MacTokens.textXs, weight: weight, ink: ink, style: wrapped)
        return struck ? self.struck(words) : words
    }

    /// `words` with a line through them, in their own ink.
    static func struck(_ words: NSAttributedString) -> NSAttributedString {
        let out = NSMutableAttributedString(attributedString: words)
        out.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: out.length))
        return out
    }

    /// Words as they are, cut to one line unless `wraps`.
    static func plain(_ text: String, _ size: CGFloat, _ weight: MacTokens.Weight = .regular, ink: MacTokens.Ink, wraps: Bool = false) -> NSAttributedString {
        plain(text, size, weight, ink: MacTokens.ns(ink), wraps: wraps)
    }

    static func plain(_ text: String, _ size: CGFloat, _ weight: MacTokens.Weight = .regular, ink: NSColor, wraps: Bool = false) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: MacTokens.scaledInter(size, weight), .foregroundColor: ink,
                                                      .paragraphStyle: wraps ? NSParagraphStyle.default : oneLine])
    }

    static func width(of words: NSAttributedString) -> CGFloat { ceil(words.size().width) }

    static func height(of words: NSAttributedString, width: CGFloat) -> CGFloat { size(of: words, width: width).height }

    /// The room `words` take when they wrap at `width`: as wide as their longest line.
    static func size(of words: NSAttributedString, width: CGFloat) -> CGSize {
        let box = words.boundingRect(with: CGSize(width: max(1, width), height: .greatestFiniteMagnitude), options: options)
        return CGSize(width: ceil(box.width), height: ceil(box.height))
    }

    /// Where a line through `words`, laid out at `width`, runs: each of their
    /// lines from end to end, half way up its small letters.
    static func middles(of words: NSAttributedString, width: CGFloat, lines: Int = 0) -> [(from: CGPoint, to: CGPoint)] {
        guard words.length > 0, let font = words.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else { return [] }
        let content = NSTextContentStorage(), manager = NSTextLayoutManager()
        let room = NSTextContainer(size: CGSize(width: max(1, width), height: .greatestFiniteMagnitude))
        room.lineFragmentPadding = 0
        room.maximumNumberOfLines = lines
        manager.textContainer = room
        content.addTextLayoutManager(manager)
        content.attributedString = words
        var found: [(from: CGPoint, to: CGPoint)] = []
        manager.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout, .ensuresExtraLineFragment]) { fragment in
            for line in fragment.textLineFragments {
                let line = (box: line.typographicBounds, baseline: line.glyphOrigin.y), top = fragment.layoutFragmentFrame.origin
                let y = top.y + line.box.minY + line.baseline - font.xHeight / 2
                found.append((CGPoint(x: top.x + line.box.minX, y: y), CGPoint(x: top.x + line.box.maxX, y: y)))
            }
            return true
        }
        return found
    }

    static func lineHeight(_ size: CGFloat) -> CGFloat {
        let font = MacTokens.scaledInter(size)
        return ceil(font.ascender - font.descender + font.leading)
    }

    // MARK: Drawing

    /// Into the current context, flipped, in the current appearance.
    func draw(scale: CGFloat) {
        for piece in pieces {
            switch piece {
            // A little room below: AppKit leaves out a line that misses its box by a hair.
            case let .words(words, rect): words.draw(with: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + 4), options: Self.options)
            case let .icon(asset, ink, rect): Self.draw(icon: asset, ink, in: rect, scale: scale)
            case let .ring(tone, rect, line):
                tone.setStroke()
                let ring = NSBezierPath(ovalIn: rect.insetBy(dx: line / 2, dy: line / 2))
                ring.lineWidth = line
                ring.stroke()
            case let .state(state, rect):
                guard let context = NSGraphicsContext.current?.cgContext else { continue }
                TaskGlyph.draw(state, in: rect, accent: MacTokens.ns(.accent).cgColor, muted: MacTokens.ns(.textMuted).cgColor,
                               warning: MacTokens.warningNS.cgColor, context: context)
            case let .tone(tone, rect, radius):
                tone.setFill()
                NSBezierPath(roundedRect: rect, xRadius: min(radius, rect.width / 2, rect.height / 2), yRadius: min(radius, rect.width / 2, rect.height / 2)).fill()
            case let .face(file, letter, rect): Self.draw(face: file, letter: letter, in: rect)
            case let .cut(drawing, rect): drawing.draw(cutTo: rect, scale: scale)
            }
        }
    }

    private func draw(cutTo rect: CGRect, scale: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        if height > rect.height + 0.5 { context.clip(to: rect) }
        context.translateBy(x: rect.minX, y: rect.minY)
        draw(scale: scale)
        guard height > rect.height + 0.5, let surface = MacTokens.ns(.surface).usingColorSpace(.sRGB) else { return }
        NSGradient(starting: surface.withAlphaComponent(0), ending: surface)?
            .draw(from: CGPoint(x: 0, y: rect.height - Self.fade), to: CGPoint(x: 0, y: rect.height), options: .drawsAfterEndingLocation)
    }

    private static func draw(icon asset: String, _ ink: NSColor, in rect: CGRect, scale: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext, let mask = KoreIcon.raster(asset: asset, size: rect.width, scale: scale) else { return }
        context.saveGState()
        defer { context.restoreGState() }
        // Images are drawn bottom up: turned over in this flipped context.
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        let box = CGRect(origin: .zero, size: rect.size)
        context.beginTransparencyLayer(in: box, auxiliaryInfo: nil)
        context.draw(mask, in: box)
        context.setBlendMode(.sourceIn)
        context.setFillColor(ink.cgColor)
        context.fill(box)
        context.endTransparencyLayer()
    }

    private static func draw(face file: CardFile?, letter: NSAttributedString, in rect: CGRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.addEllipse(in: rect)
        context.clip()
        if let picture = file.flatMap(CardPictures.shared.cached) {
            // Filled, its middle kept.
            let fill = max(rect.width / CGFloat(picture.width), rect.height / CGFloat(picture.height))
            let size = CGSize(width: CGFloat(picture.width) * fill, height: CGFloat(picture.height) * fill)
            context.translateBy(x: rect.midX, y: rect.midY)
            context.scaleBy(x: 1, y: -1)
            context.draw(picture, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
            return
        }
        MacTokens.ns(file == nil ? .surfaceActive : .surfaceHover).setFill()
        rect.fill()
        guard file == nil else { return }
        let size = letter.size()
        letter.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }
}

extension CardDrawing {
    /// What the drawing says, for VoiceOver.
    var spoken: [String] {
        pieces.flatMap { piece -> [String] in
            switch piece {
            case let .words(words, _): words.string == "•" ? [] : [words.string]
            case let .cut(drawing, _): drawing.spoken
            case .icon, .ring, .state, .tone, .face: []
            }
        }
    }
}

/// The drawings made lately, so what was seen before is not measured again
/// when it scrolls back in.
@MainActor final class DrawingsKept<Content: Hashable, Drawing> {
    private struct Key: Hashable { let content: Content, width: CGFloat }
    private var drawings: [Key: Drawing] = [:]
    /// Far more than a screen holds, a few KB each.
    private static var most: Int { 800 }

    /// `make`'s drawing, or the one it made before; kept only where `keeps` says so.
    func drawing(of content: Content, width: CGFloat, keeps: (Drawing) -> Bool = { _ in true }, make: () -> Drawing) -> Drawing {
        let key = Key(content: content, width: width)
        if let known = drawings[key] { return known }
        let made = make()
        if keeps(made) {
            if drawings.count >= Self.most { drawings.removeAll(keepingCapacity: true) }
            drawings[key] = made
        }
        return made
    }
}

/// The layer a `CardDrawing` is drawn in: drawn once, then moved by the
/// window server as its card or row scrolls.
final class CardInkLayer: CALayer {
    var drawing: CardDrawing? { didSet { setNeedsDisplay() } }
    var appearance: NSAppearance?

    /// At `place`, sharp on the screen of `view` and in its appearance.
    @MainActor func fit(_ place: CGRect, on view: NSView) {
        let sharp = view.window?.backingScaleFactor ?? 2
        if contentsScale != sharp { contentsScale = sharp; setNeedsDisplay() }
        if appearance !== view.effectiveAppearance { appearance = view.effectiveAppearance; setNeedsDisplay() }
        if bounds.size != place.size { setNeedsDisplay() }
        // By its middle: one that is pressed is scaled, and a frame set then would be wrong.
        bounds = CGRect(origin: .zero, size: place.size)
        position = CGPoint(x: place.midX, y: place.midY)
    }

    override func draw(in context: CGContext) {
        // A layer whose tree is not turned over hands a context that isn't either.
        if !contentsAreFlipped() {
            context.translateBy(x: 0, y: bounds.height)
            context.scaleBy(x: 1, y: -1)
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        let scale = contentsScale
        MainActor.assumeIsolated {
            (appearance ?? NSApp.effectiveAppearance).performAsCurrentDrawingAppearance { drawing?.draw(scale: scale) }
        }
    }
}
