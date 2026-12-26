import UIKit

/// A selection's highlight starts where a line's words start, as Craft
/// draws it: a list item's or quote's line inside a selection lit from the
/// page's edge spilled over the bullet, the checkbox and the quote bar.
extension NoteTextView {
    /// The lines `rects` light, each from its text's column. The line the
    /// selection starts on is lit from the `start` caret when that stands
    /// before the column (a number, which is text).
    func fromFirstLetters(_ rects: [UITextSelectionRect], start: CGRect) -> [UITextSelectionRect] {
        let edge = textContainerInset.left + textContainer.lineFragmentPadding
        return rects.map { rect in
            let frame = rect.rect
            // Only a line lit from the edge: a selection that starts inside a
            // line already starts at its letter.
            guard frame.width > 0.5, abs(frame.minX - edge) < 1.5 else { return rect }
            var column = edge + textIndent(ofLineAt: frame.midY)
            if start.midY >= frame.minY, start.midY <= frame.maxY { column = min(column, start.minX) }
            column = min(column, frame.maxX)
            guard column > frame.minX + 0.5 else { return rect }
            return MovedSelectionRect(rect, frame: CGRect(x: column, y: frame.minY, width: frame.maxX - column, height: frame.height))
        }
    }

    /// How far from the page's edge the styler sets the text of the line
    /// drawn at `y`. A numbered item's first line starts at its number, before
    /// the words' column; a callout's starts after its icon, past the column.
    private func textIndent(ofLineAt y: CGFloat) -> CGFloat {
        let point = CGPoint(x: 0, y: y - textContainerInset.top)
        guard let manager = textLayoutManager, let fragment = manager.textLayoutFragment(for: point) else { return 0 }
        let at = manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location)
        guard at >= 0, at < textStorage.length,
              let style = textStorage.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle else { return 0 }
        guard style.firstLineHeadIndent > style.headIndent, let first = fragment.textLineFragments.first else { return style.headIndent }
        return point.y < fragment.layoutFragmentFrame.minY + first.typographicBounds.maxY ? style.firstLineHeadIndent : style.headIndent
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
