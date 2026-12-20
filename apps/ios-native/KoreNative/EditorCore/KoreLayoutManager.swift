#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The TextKit 1 engine. Hidden syntax gets no glyph, so it takes no room
/// and the caret has nowhere to stand in it; list markers are drawn in the
/// gutter. Only what is asked for is laid out, so a key in a long note costs
/// what it does in a short one.
final class KoreLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    private var kept = EditorTheme()

    /// The sizes and inks, made again only when the body size moved.
    var theme: EditorTheme {
        if kept.bodySize != Tokens.bodySize { kept = EditorTheme() }
        return kept
    }

    override init() {
        super.init()
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        delegate = self
        allowsNonContiguousLayout = true
    }

    // MARK: Hidden syntax

    /// No glyph for a hidden character. Line ends keep theirs: they are what
    /// ends the line. Syntax that starts a line (`- `, `# `, a nesting tab)
    /// is a control glyph with no advance instead of `.null`: TextKit 1's
    /// typesetter hangs null glyphs that follow a line end on the line
    /// above, so the item's line no longer starts its paragraph and loses
    /// the paragraph's spacing.
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes charIndexes: UnsafePointer<Int>,
        font aFont: PFont,
        forGlyphRange glyphRange: NSRange
    ) -> Int {
        let count = glyphRange.length
        guard count > 0, let storage = textStorage else { return 0 }
        let first = min(charIndexes[0], charIndexes[count - 1]), last = max(charIndexes[0], charIndexes[count - 1])
        var hidden: [NSRange] = []
        storage.enumerateAttribute(.koreHidden, in: NSRange(location: first, length: last - first + 1)) { value, range, _ in
            if value != nil { hidden.append(range) }
        }
        // Most text: TextKit's own glyphs stand.
        guard !hidden.isEmpty else { return 0 }
        let text = storage.mutableString
        var properties = Array(UnsafeBufferPointer(start: props, count: count))
        // Character indexes only grow along the glyphs (one glyph per
        // character here), so one pass over the sorted runs: a batch costs
        // its glyphs plus its runs, not their product.
        var run = 0
        // Whether the hidden characters being walked start their line.
        var leading = false, leadingRun = -1
        for i in 0..<count {
            let at = charIndexes[i]
            if i > 0, at < charIndexes[i - 1] { run = 0; leadingRun = -1 }
            while run < hidden.count, NSMaxRange(hidden[run]) <= at { run += 1 }
            guard run < hidden.count else { break }
            guard hidden[run].location <= at else { continue }
            if Self.endsLine(text.character(at: at)) {
                leading = true
                leadingRun = run
                continue
            }
            if leadingRun != run {
                leading = startsLine(at, in: storage)
                leadingRun = run
            }
            properties[i] = leading ? .controlCharacter : .null
        }
        setGlyphs(glyphs, properties: properties, characterIndexes: charIndexes, font: aFont, forGlyphRange: glyphRange)
        return count
    }

    private static func endsLine(_ c: unichar) -> Bool { c == 10 || c == 13 || c == 0x2029 }

    /// Whether only hidden characters stand between the start of its line
    /// and `index`.
    private func startsLine(_ index: Int, in storage: NSTextStorage) -> Bool {
        let start = storage.mutableString.lineRange(for: NSRange(location: index, length: 0)).location
        guard start < index else { return true }
        var run = NSRange()
        let scope = NSRange(location: start, length: index - start + 1)
        return storage.attribute(.koreHidden, at: start, longestEffectiveRange: &run, in: scope) != nil && NSMaxRange(run) > index
    }

    /// A hidden control glyph (syntax that starts a line) takes no room.
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldUse action: NSLayoutManager.ControlCharacterAction,
        forControlCharacterAt charIndex: Int
    ) -> NSLayoutManager.ControlCharacterAction {
        guard let storage = textStorage, charIndex < storage.length,
              storage.attribute(.koreHidden, at: charIndex, effectiveRange: nil) != nil,
              !Self.endsLine(storage.mutableString.character(at: charIndex)) else { return action }
        return .zeroAdvancement
    }

    /// Whether the glyph at `glyph` is hidden syntax.
    func isHidden(glyph: Int) -> Bool {
        let property = propertyForGlyph(at: glyph)
        if property.contains(.null) { return true }
        guard property.contains(.controlCharacter), let storage = textStorage else { return false }
        let at = characterIndexForGlyph(at: glyph)
        return at < storage.length && storage.attribute(.koreHidden, at: at, effectiveRange: nil) != nil
            && !Self.endsLine(storage.mutableString.character(at: at))
    }

    // A change of style that hides or shows characters needs no code here:
    // NSLayoutManager's own processEditing invalidates the glyphs and the
    // layout of every edited range, attributes included. Asking for a glyph
    // range from inside it fills glyph holes while the storage is still
    // editing, which TextKit refuses with an exception.

    // MARK: Lines

    /// The first glyph that shows in `glyphs`.
    private func firstShown(in glyphs: NSRange) -> Int? {
        (glyphs.location..<NSMaxRange(glyphs)).first { !isHidden(glyph: $0) }
    }

    /// The height of a line in the style of the character at `index`, with
    /// nothing on it, and its baseline from the top.
    private func emptyLine(at index: Int) -> (height: CGFloat, baseline: CGFloat) {
        let font = textStorage?.attribute(.font, at: index, effectiveRange: nil) as? PFont ?? theme.body
        var height = font.textHeight
        if let style = textStorage?.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle {
            if style.lineHeightMultiple > 0 { height *= style.lineHeightMultiple }
            height = max(height, style.minimumLineHeight)
            if style.maximumLineHeight > 0 { height = min(height, style.maximumLineHeight) }
        }
        return (height, max(0, height + font.descender))
    }

    /// A line with nothing but hidden syntax (`- ` at the note's end) is as
    /// tall as it will be with words. Every other line has its height from
    /// its paragraph style.
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<CGRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<CGRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        guard glyphRange.length > 0, isHidden(glyph: glyphRange.location), firstShown(in: glyphRange) == nil else { return false }
        let line = emptyLine(at: characterIndexForGlyph(at: glyphRange.location))
        lineFragmentRect.pointee.size.height = line.height
        lineFragmentUsedRect.pointee.size.height = line.height
        baselineOffset.pointee = line.baseline
        return true
    }

    /// The empty line after the final newline is a body line, whatever the
    /// paragraph above it looks like (a heading, a collapsed blank line).
    override func setExtraLineFragmentRect(_ fragmentRect: CGRect, usedRect: CGRect, textContainer container: NSTextContainer) {
        var fragment = fragmentRect, used = usedRect
        if fragment.height > 0 {
            fragment.size.height = theme.lineHeight
            used.origin.y = fragment.minY
            used.size.height = theme.lineHeight
        }
        super.setExtraLineFragmentRect(fragment, usedRect: used, textContainer: container)
    }

    /// The line holding the character at `index`, in the text container:
    /// laid out if it was not. `isEmpty` when all of it is hidden.
    func line(at index: Int) -> (rect: CGRect, baseline: CGFloat, isEmpty: Bool)? {
        guard let storage = textStorage, index >= 0, index < storage.length else { return nil }
        var glyphs = NSRange()
        let rect = lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: index), effectiveRange: &glyphs)
        if let shown = firstShown(in: glyphs) { return (rect, rect.minY + location(forGlyphAt: shown).y, false) }
        return (rect, rect.minY + emptyLine(at: index).baseline, true)
    }

    // MARK: The page

    /// The characters of the lines in `rect`, laid out if they were not.
    func characters(in rect: CGRect) -> NSRange? {
        guard let container = textContainers.first else { return nil }
        let glyphs = glyphRange(forBoundingRect: rect, in: container)
        return glyphs.length > 0 ? characterRange(forGlyphRange: glyphs, actualGlyphRange: nil) : nil
    }

    /// Where the line holding the character at `index` ends; nil while it
    /// waits for its layout. Lays nothing out, so it can be asked during one.
    func laidOutBottom(at index: Int) -> CGFloat? {
        let rect = lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: index), effectiveRange: nil, withoutAdditionalLayout: true)
        return rect.height > 0 ? rect.maxY : nil
    }

    /// Where the text ends, its empty last line included; nil while the end
    /// waits for its layout.
    func laidOutEnd() -> CGFloat? {
        guard let storage = textStorage, storage.length > 0 else { return nil }
        guard Self.endsLine(storage.mutableString.character(at: storage.length - 1)) else { return laidOutBottom(at: storage.length - 1) }
        return extraLineFragmentRect.height > 0 ? extraLineFragmentRect.maxY : nil
    }

    /// The heights of the paragraphs in `range`. Lays out the whole text:
    /// for the few paragraphs `ParagraphRuler` measures, never for a page.
    func paragraphHeights(in range: NSRange) -> [CGFloat] {
        guard let storage = textStorage, storage.length > 0 else { return [] }
        ensureLayout(forCharacterRange: NSRange(location: 0, length: storage.length))
        func top(_ index: Int) -> CGFloat { lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: index), effectiveRange: nil).minY }
        let text = storage.mutableString
        var edges: [CGFloat] = []
        var at = range.location
        while at < NSMaxRange(range) {
            edges.append(top(at))
            at = NSMaxRange(text.paragraphRange(for: NSRange(location: at, length: 0)))
        }
        edges.append(at < storage.length ? top(at) : laidOutEnd() ?? edges.last ?? 0)
        return zip(edges, edges.dropFirst()).map { $1 - $0 }
    }

    // MARK: Drawing

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let context = EditorPlatform.context else { return }
        let text = storage.mutableString
        storage.enumerateAttribute(.koreMarker, in: characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)) { value, range, _ in
            // On the item's first line only: what is drawn may start further down it.
            guard let marker = value as? ListMarker,
                  range.location == 0 || Self.endsLine(text.character(at: range.location - 1)) else { return }
            draw(marker, at: range.location, origin: origin, in: context)
        }
    }

    /// The checkbox or dot, centred in its column left of the item's text
    /// and on the height of its small letters.
    private func draw(_ marker: ListMarker, at index: Int, origin: CGPoint, in context: CGContext) {
        guard let first = line(at: index) else { return }
        let look = theme
        let indent = (textStorage?.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle)?.firstLineHeadIndent ?? 0
        let padding = textContainers.first?.lineFragmentPadding ?? 0
        let center = CGPoint(x: origin.x + padding + indent - look.markerColumn / 2, y: origin.y + first.baseline - look.xHeight / 2)
        func square(_ side: CGFloat) -> CGRect { CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side) }
        switch marker.kind {
        case .bullet:
            context.setFillColor(EditorPlatform.resolved(look.muted).cgColor)
            context.fillEllipse(in: square(look.dot))
        case .task(let state) where state != .done:
            // TextKit 1 is on its way out: every open state reads as an open box.
            icon("Circle", size: look.box, ink: look.muted)?.draw(in: square(look.box))
        case .task:
            context.setFillColor(EditorPlatform.resolved(look.ticked).withAlphaComponent(0.6).cgColor)
            context.fillEllipse(in: square(look.box))
            icon("Check", size: look.box * 0.62, ink: look.onTicked)?.draw(in: square(look.box * 0.62))
        }
    }

    /// The circle and the check, each kept in the ink it was last drawn in.
    private var icons: [String: (size: CGFloat, ink: PColor, image: PImage)] = [:]
    private func icon(_ name: String, size: CGFloat, ink: PColor) -> PImage? {
        let tint = EditorPlatform.resolved(ink)
        if let drawn = icons[name], drawn.size == size, drawn.ink == tint { return drawn.image }
        guard let image = EditorPlatform.icon(name, size: size, ink: tint) else { return nil }
        icons[name] = (size, tint, image)
        return image
    }
}
