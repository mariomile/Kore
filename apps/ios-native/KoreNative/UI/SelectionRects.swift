import UIKit

/// A selection's highlight starts where a line's words start, as Craft
/// draws it: a list item's or quote's line inside a selection lit from the
/// page's edge spilled over the bullet, the checkbox and the quote bar.
extension NoteTextView {
    /// Off only for the selection probe's before pictures.
    static var selectionStartsAtWords = true

    /// The lines `rects` light, each from its first letter.
    func fromFirstLetters(_ rects: [UITextSelectionRect]) -> [UITextSelectionRect] {
        guard Self.selectionStartsAtWords, textStorage.length > 0 else { return rects }
        let edge = textContainerInset.left + textContainer.lineFragmentPadding
        return rects.map { rect in
            // Only a line lit from the edge (or from the caret's own left
            // side there): a selection that starts inside a line already
            // starts at its letter.
            guard rect.rect.width > 0.5, abs(rect.rect.minX - edge) < 1.5, let words = wordsStart(onLineAt: rect.rect.midY),
                  words > rect.rect.minX + 0.5, words < rect.rect.maxX else { return rect }
            return MovedSelectionRect(rect, frame: CGRect(x: words, y: rect.rect.minY, width: rect.rect.maxX - words, height: rect.rect.height))
        }
    }

    /// Where the words of the line drawn at `y` start: after its indent, its
    /// list marker or checkbox and its quote marks, nil when there is no word.
    func wordsStart(onLineAt y: CGFloat) -> CGFloat? {
        guard let start = closestPosition(to: CGPoint(x: 0, y: y)) else { return nil }
        let text = textStorage.string as NSString
        var at = offset(from: beginningOfDocument, to: start)
        guard at < text.length else { return nil }
        let paragraph = text.paragraphRange(for: NSRange(location: at, length: 0))
        let end = NSMaxRange(paragraph)
        // Past the paragraph's marker: a hidden one leaves several places at the edge.
        var words = paragraph.location
        let line = text.substring(with: paragraph)
        if let marker = line.range(of: BlockModel.listPattern, options: .regularExpression) { words += (String(line[marker]) as NSString).length }
        // Quote marks, nested or not.
        while words + 1 < end, text.character(at: words) == 62 { words += 1; while words < end, text.character(at: words) == 32 { words += 1 } }
        at = max(at, words)
        // Past any hidden syntax and spaces: the first letter that is drawn.
        while at < end {
            let ch = text.character(at: at)
            let font = textStorage.attribute(.font, at: at, effectiveRange: nil) as? UIFont
            if ch == 10 { return nil }
            if ch != 32, ch != 9, (font?.pointSize ?? 0) > 1 { break }
            at += 1
        }
        guard at < end, let p = position(from: beginningOfDocument, offset: at), let q = position(from: p, offset: 1),
              let one = textRange(from: p, to: q) else { return nil }
        // The letter's end less its width: UIKit's start edge carries the
        // collapsed marker's kern (CaretRectTests).
        let letter = textStorage.attributedSubstring(from: NSRange(location: at, length: 1))
        let x = firstRect(for: one).maxX - letter.size().width
        return x.isFinite ? x : nil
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
