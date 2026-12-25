import UIKit

/// A selection's highlight starts where a line's words start, as Craft
/// draws it: a list item's or quote's line inside a selection lit from the
/// page's edge spilled over the bullet, the checkbox and the indent.
extension NoteTextView {
    /// The lines `rects` light, each from its text's column. The line the
    /// selection starts on is lit from the `start` caret when that stands
    /// before the column (a number, which is text).
    func fromFirstLetters(_ rects: [UITextSelectionRect], start: CGRect) -> [UITextSelectionRect] {
        let edge = textContainerInset.left + textContainer.lineFragmentPadding
        let frames = rects.map(\.rect)
        // Only the lines lit from the edge: a selection that starts inside a
        // line already starts at its letter.
        let lit = frames.indices.filter { frames[$0].width > 0.5 && abs(frames[$0].minX - edge) < 1.5 }
        var moved = rects
        for (index, indent) in zip(lit, textIndents(ofLinesAt: lit.map { frames[$0].midY })) {
            let frame = frames[index]
            var column = edge + indent
            if start.midY >= frame.minY, start.midY <= frame.maxY { column = min(column, start.minX) }
            column = min(column, frame.maxX)
            guard column > frame.minX + 0.5 else { continue }
            moved[index] = MovedSelectionRect(rects[index], frame: CGRect(x: column, y: frame.minY, width: frame.maxX - column, height: frame.height))
        }
        return moved
    }

    /// How far from the page's edge the styler sets the text of the lines
    /// drawn at `heights`. Read in one walk down the page: TextKit takes far
    /// longer to find each line by its height, and a long selection has thousands.
    private func textIndents(ofLinesAt heights: [CGFloat]) -> [CGFloat] {
        var indents = Array(repeating: CGFloat(0), count: heights.count)
        var lines = heights.indices.sorted { heights[$0] < heights[$1] }[...]
        guard let manager = textLayoutManager, let top = lines.first else { return indents }
        let first = manager.textLayoutFragment(for: CGPoint(x: 0, y: heights[top] - textContainerInset.top))
        manager.enumerateTextLayoutFragments(from: first?.rangeInElement.location ?? manager.documentRange.location, options: []) { fragment in
            let frame = fragment.layoutFragmentFrame
            while let line = lines.first, case let y = heights[line] - textContainerInset.top, y < frame.maxY {
                if y >= frame.minY { indents[line] = textIndent(of: fragment, at: y - frame.minY) }
                lines.removeFirst()
            }
            return !lines.isEmpty
        }
        return indents
    }

    /// The indent of the line `y` points down a paragraph. A numbered item's
    /// first line starts at its number, before the words' column; a callout's
    /// starts after its icon, past the column.
    private func textIndent(of fragment: NSTextLayoutFragment, at y: CGFloat) -> CGFloat {
        guard let manager = textLayoutManager else { return 0 }
        let at = manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location)
        guard at >= 0, at < textStorage.length,
              let style = textStorage.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle else { return 0 }
        guard style.firstLineHeadIndent > style.headIndent, let first = fragment.textLineFragments.first else { return style.headIndent }
        return y < first.typographicBounds.maxY ? style.firstLineHeadIndent : style.headIndent
    }

    /// `rects` on whole pixels down the page, each line down to the next one.
    /// UIKit's stand on fractions of a pixel, and the first line, drawn on its
    /// own, could leave a bright hairline over the second.
    func seamless(_ rects: [UITextSelectionRect]) -> [UITextSelectionRect] {
        let scale = max(traitCollection.displayScale, 1)
        let onPixel = { (y: CGFloat) in (y * scale).rounded() / scale }
        // Folded lines have no height to round.
        let lines = rects.indices.filter { rects[$0].rect.width > 0.5 && rects[$0].rect.height >= 1 }
            .sorted { rects[$0].rect.minY < rects[$1].rect.minY }
        let tops = lines.map { onPixel(rects[$0].rect.minY) }
        var joined = rects
        for (place, line) in lines.enumerated() {
            let frame = rects[line].rect
            var foot = onPixel(frame.maxY)
            if let next = tops[(place + 1)...].first(where: { $0 >= foot }), next - foot <= 1 { foot = next }
            joined[line] = MovedSelectionRect(rects[line], frame: CGRect(x: frame.minX, y: tops[place], width: frame.width, height: foot - tops[place]))
        }
        return joined
    }

    // MARK: A selection longer than the screen

    /// The selection, when `range` is what UIKit asks for to draw it: all of
    /// it, or of a long one the paragraphs about on screen. Answered with that
    /// part alone, UIKit put the start handle on the part's first line, and the
    /// lines a scroll brought in above it stayed bare. Whole paragraphs, line
    /// breaks and all, tell its question from ours: a found word, a link or an
    /// agent's line has no line break.
    func selection(drawnBy range: UITextRange) -> UITextRange? {
        guard let selected = selectedTextRange else { return nil }
        let whole = characters(of: selected), asked = characters(of: range)
        if asked != whole, UserDefaults.standard.bool(forKey: "KoreWithoutSelectionCure") { return nil }
        guard asked.length > 0, NSIntersectionRange(asked, whole) == asked else { return nil }
        let paragraphs = (textStorage.string as NSString).paragraphRange(for: asked)
        return NSIntersectionRange(paragraphs, whole) == asked ? selected : nil
    }

    /// The part of the selection UIKit lights: its lines near the screen, laid
    /// out. TextKit has rects for lines it laid out alone, so a long selection
    /// was lit where the page stood when it was made and nowhere else
    /// (`SelectionDisplay.follow` moves the part along as the page scrolls).
    func nearScreen(_ selection: UITextRange) -> UITextRange {
        let whole = characters(of: selection), part = selectionDisplay.part(of: whole)
        guard part != whole, let from = position(from: beginningOfDocument, offset: part.location),
              let to = position(from: from, offset: part.length), let near = textRange(from: from, to: to) else { return selection }
        if let manager = textLayoutManager, let top = manager.location(manager.documentRange.location, offsetBy: part.location),
           let foot = manager.location(top, offsetBy: part.length), let lines = NSTextRange(location: top, end: foot) {
            manager.ensureLayout(for: lines)
        }
        return near
    }

    /// TextKit's viewport stands where the page was, short of the screen's top
    /// or foot: scrolled by code, the page can be a screen ahead of it.
    var viewportLags: Bool {
        guard let manager = textLayoutManager, let shown = manager.textViewportLayoutController.viewportRange,
              let end = manager.location(shown.endLocation, offsetBy: -1),
              let first = manager.textLayoutFragment(for: shown.location), let last = manager.textLayoutFragment(for: end) else { return false }
        let top = contentOffset.y + adjustedContentInset.top - textContainerInset.top
        let foot = contentOffset.y + bounds.height - adjustedContentInset.bottom - textContainerInset.top
        let document = manager.documentRange
        return first.layoutFragmentFrame.minY > max(top, 0) + 1 && shown.location.compare(document.location) == .orderedDescending
            || last.layoutFragmentFrame.maxY < foot - 1 && shown.endLocation.compare(document.endLocation) == .orderedAscending
    }

    /// `rects` with the ends of the selection that are off `near`: nothing to
    /// light there, but its two handles stand on them.
    func withFarEnds(_ rects: [UITextSelectionRect], of range: UITextRange, near: UITextRange, start: CGRect, end: CGRect) -> [UITextSelectionRect] {
        let startsAbove = near.isEmpty || compare(near.start, to: range.start) == .orderedDescending
        let endsBelow = near.isEmpty || compare(near.end, to: range.end) == .orderedAscending
        guard startsAbove || endsBelow else { return rects }
        // The part's own ends are no ends of the selection.
        var rects: [UITextSelectionRect] = near.isEmpty ? [] : rects.map { rect in
            rect.containsStart && startsAbove || rect.containsEnd && endsBelow
                ? MovedSelectionRect(rect, frame: rect.rect, isFirst: rect.containsStart && !startsAbove, isLast: rect.containsEnd && !endsBelow) : rect
        }
        if startsAbove {
            rects.insert(DrawnSelectionRect(CGRect(x: start.minX, y: start.minY, width: 0, height: start.height), isFirst: true), at: 0)
        }
        if endsBelow {
            rects.append(DrawnSelectionRect(CGRect(x: end.minX, y: end.minY, width: 0, height: end.height), isLast: true))
        }
        return rects
    }

    func characters(of range: UITextRange) -> NSRange {
        NSRange(location: offset(from: beginningOfDocument, to: range.start), length: offset(from: range.start, to: range.end))
    }
}

/// A rect of UIKit's selection with its frame or its ends changed, the rest kept.
final class MovedSelectionRect: UITextSelectionRect {
    private let base: UITextSelectionRect
    private let frame: CGRect
    private let isFirst: Bool
    private let isLast: Bool

    /// An end of the selection as `base` is, unless told otherwise.
    init(_ base: UITextSelectionRect, frame: CGRect, isFirst: Bool? = nil, isLast: Bool? = nil) {
        self.base = base
        self.frame = frame
        self.isFirst = isFirst ?? base.containsStart
        self.isLast = isLast ?? base.containsEnd
        super.init()
    }

    override var rect: CGRect { frame }
    override var writingDirection: NSWritingDirection { base.writingDirection }
    override var containsStart: Bool { isFirst }
    override var containsEnd: Bool { isLast }
    override var isVertical: Bool { base.isVertical }
}
