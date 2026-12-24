#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

extension NSTextLayoutFragment {
    /// The paragraph's own lines. After a note's final newline TextKit hangs
    /// the empty last line on the last paragraph's fragment, set down by that
    /// paragraph's room (a whole picture's above, a title's properties below):
    /// anything that counts it draws far below its paragraph.
    var ownLines: ArraySlice<NSTextLineFragment> {
        let lines = textLineFragments
        guard lines.count > 1, lines.last?.characterRange.length == 0 else { return lines[...] }
        return lines.dropLast()
    }

    /// The empty line after the note's final newline, when this is the
    /// paragraph above it: where a first letter will stand, one line of plain
    /// text (`height`) right under that paragraph and the room it keeps after
    /// it (a card's padding, a title's properties). TextKit's own place for it
    /// is not that one: it repeats the paragraph's room above (a whole
    /// picture's), leaves out the room after an empty line, makes the line as
    /// low as a block break, or has none yet right after a Return.
    func emptyLastLine(height: CGFloat) -> (minY: CGFloat, maxY: CGFloat)? {
        guard (textElement as? NSTextParagraph)?.attributedString.string.utf16.last == 10, let top = lastParagraphBottom else { return nil }
        return (top, top + height)
    }

    /// Where the note's last paragraph ends, in its fragment: under its own
    /// lines and the room it keeps after them. Nil on any other paragraph.
    var lastParagraphBottom: CGFloat? {
        guard let end = textLayoutManager?.documentRange.endLocation, rangeInElement.endLocation.compare(end) == .orderedSame,
              let paragraph = (textElement as? NSTextParagraph)?.attributedString, paragraph.length > 0, let last = ownLines.last else { return nil }
        let after = (paragraph.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacing ?? 0
        return last.typographicBounds.maxY + after
    }
}
