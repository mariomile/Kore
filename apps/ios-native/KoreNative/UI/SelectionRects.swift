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
}

/// A rect of UIKit's selection with its frame moved, the rest kept.
final class MovedSelectionRect: UITextSelectionRect {
    private let base: UITextSelectionRect
    private let frame: CGRect

    init(_ base: UITextSelectionRect, frame: CGRect) {
        self.base = base
        self.frame = frame
        super.init()
    }

    override var rect: CGRect { frame }
    override var writingDirection: NSWritingDirection { base.writingDirection }
    override var containsStart: Bool { base.containsStart }
    override var containsEnd: Bool { base.containsEnd }
    override var isVertical: Bool { base.isVertical }
}
