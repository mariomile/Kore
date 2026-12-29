import UIKit

/// Where a block stands on the page.
extension BlockSelector {
    /// A selected block's card: its rows, from one inset left of the text
    /// column to one inset from the page's right edge, its ring inside.
    func cardRect(of range: NSRange, in view: UITextView) -> CGRect {
        let band = rect(of: range, in: view)
        let left = view.textContainerInset.left + view.textContainer.lineFragmentPadding - Tokens.space2
        let right = view.bounds.width - Tokens.space2
        return CGRect(x: left, y: band.minY, width: right - left, height: band.height)
    }

    /// Where the block at `start` begins, in the window.
    func top(of start: Int, in view: UITextView) -> CGFloat {
        view.convert(rect(of: NSRange(location: start, length: 0), in: view), to: nil).minY
    }

    /// The rows `range` shows and a little room around them: from its first
    /// line's top to its last line's bottom, centred on the letters, or
    /// around the whole card a block draws.
    func rect(of range: NSRange, in view: UITextView) -> CGRect {
        let text = view.textStorage.string as NSString
        guard let layout = view.textLayoutManager, let content = layout.textContentManager, text.length > 0,
              let first = content.location(content.documentRange.location, offsetBy: min(range.location, text.length - 1)),
              let head = layout.textLayoutFragment(for: first) else {
            return CGRect(x: 0, y: 0, width: view.bounds.width, height: 20)
        }
        var lastOffset = max(range.location, NSMaxRange(range) - 1)
        if lastOffset > range.location, text.character(at: lastOffset) == 10 { lastOffset -= 1 }
        lastOffset = min(lastOffset, text.length - 1)
        let tail = content.location(content.documentRange.location, offsetBy: lastOffset).flatMap { layout.textLayoutFragment(for: $0) } ?? head
        // A line not laid out yet has no height: it would get no card.
        for fragment in [head, tail] where fragment.state != .layoutAvailable { layout.ensureLayout(for: fragment.rangeInElement) }
        let inset = view.textContainerInset.top
        var top = head.layoutFragmentFrame.minY + inset
        let part = { (offset: Int) in view.textStorage.attribute(.koreCard, at: offset, effectiveRange: nil) as? CardPart }
        var above = Tokens.space1, below = Tokens.space1
        // A callout or an X post sits on its own card: the selection's goes
        // around that one, the same inset on every side.
        if range.location < text.length, let card = part(range.location), card.filled, card.first {
            top += card.marginAbove
            above = Tokens.space2
        // A table's border stands a little outside its first and last rows' letters.
        } else if range.location < text.length, let card = part(range.location), card.grid, card.first {
            top += Tokens.space2
        // A closed page is all on its title's line.
        } else if let row = head as? MarkerFragment, row.page?.closed == true, let card = row.blockFrame {
            return CGRect(x: 0, y: top + card.minY - Tokens.space1, width: view.bounds.width, height: card.height + 2 * Tokens.space1)
        // A card (an embedded note) is drawn in room reserved above its line.
        } else if range.location >= text.length || view.textStorage.attribute(.koreBlock, at: range.location, effectiveRange: nil) == nil,
           let line = head.ownLines.first {
            top += line.typographicBounds.minY + (line.lettersDrop ?? 0)
        }
        // Never the empty line TextKit hangs on a note's last paragraph.
        let end: CGFloat
        if let card = part(lastOffset), card.filled, card.last, let row = tail as? MarkerFragment {
            end = row.cardHeight(card)
            below = Tokens.space2
        } else if let card = part(lastOffset), card.grid, card.last, let row = tail as? MarkerFragment {
            end = row.cardHeight(card) - Tokens.space2
        } else {
            end = tail.ownLines.last.map { $0.typographicBounds.maxY + ($0.lettersDrop ?? 0) } ?? tail.layoutFragmentFrame.height
        }
        let bottom = max(tail.layoutFragmentFrame.minY + end + inset, top)
        return CGRect(x: 0, y: top - above, width: view.bounds.width, height: bottom - top + above + below)
    }
}

extension NSTextLineFragment {
    /// How far the letters sit below the middle of the line's box: a set line
    /// height puts the extra room above them. Nil without letters, or in a
    /// line as tall as the picture it holds.
    var lettersDrop: CGFloat? {
        var font: UIFont?
        attributedString.enumerateAttribute(.font, in: characterRange) { value, _, _ in
            if let value = value as? UIFont, value.pointSize > font?.pointSize ?? 1 { font = value }
        }
        let bounds = typographicBounds
        guard let font, bounds.height < 2 * font.lineHeight else { return nil }
        return glyphOrigin.y - (font.ascender + font.descender) / 2 - bounds.height / 2
    }

    /// The middle of the letters, in the fragment's coordinates: where what
    /// follows the last word is centred. The box's own middle is above them.
    var lettersMidY: CGFloat { typographicBounds.midY + (lettersDrop ?? 0) }
}
