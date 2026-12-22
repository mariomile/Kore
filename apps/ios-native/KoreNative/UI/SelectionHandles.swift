import CoreText
import UIKit

/// A selection's two handles stand clear of the letters they hold, as Craft
/// draws them. UIKit draws the start handle's bar from the selection's start
/// edge rightwards and centres the end handle's bar on its end edge, both as
/// wide as the caret (measured by SelectionProbeTests). With the edges on the
/// caret, the start bar lay on the first letter's left stroke (an "f" by
/// 0.6 pt) and the end bar on the last letter's right one (an "i" by 1.3 pt):
/// Mario, 2026-12-21, "la selezione taglia sempre la prima lettera". The
/// edges move out until both bars keep off the selected letters' ink.
extension NoteTextView {
    /// Room between a bar and the ink it stands beside.
    static let handleClearance: CGFloat = 0.5

    /// The carets at a selection's two ends, moved out so that the handles'
    /// bars keep off the selected letters' ink.
    func handleEdges(for range: UITextRange, start: CGRect, end: CGRect) -> (start: CGRect, end: CGRect) {
        var start = start, end = end
        let from = offset(from: beginningOfDocument, to: range.start)
        let to = offset(from: beginningOfDocument, to: range.end)
        if let ink = firstInk(from: from, before: to, near: start), leftToRight(at: range.start) {
            start.origin.x = min(start.minX, ink.minX - Self.handleClearance - start.width)
        }
        if to > from, let ink = inkRect(at: to - 1), Self.sameRow(ink, end), leftToRight(at: range.end) {
            end.origin.x = max(end.minX, ink.maxX + Self.handleClearance + end.width / 2)
        }
        return (start, end)
    }

    /// The drawn ink of the character at `offset`, in the view's coordinates:
    /// its glyph's bounding box where TextKit sets it. Nil for a space, a
    /// break, or syntax the styler hides.
    func inkRect(at offset: Int) -> CGRect? {
        guard offset >= 0, offset < textStorage.length else { return nil }
        let ch = (textStorage.string as NSString).character(at: offset)
        guard ch != 32, ch != 9, ch != 10,
              let font = textStorage.attribute(.font, at: offset, effectiveRange: nil) as? UIFont, font.pointSize > 1,
              let p = position(from: beginningOfDocument, offset: offset), let q = position(from: p, offset: 1),
              let one = textRange(from: p, to: q) else { return nil }
        let letter = textStorage.attributedSubstring(from: NSRange(location: offset, length: 1))
        var chars = Array(letter.string.utf16), glyphs = [CGGlyph](repeating: 0, count: chars.count)
        guard CTFontGetGlyphsForCharacters(font as CTFont, &chars, &glyphs, chars.count) else { return nil }
        let box = CTFontGetBoundingRectsForGlyphs(font as CTFont, .horizontal, glyphs, nil, 1)
        let slot = firstRect(for: one)
        guard slot.width.isFinite, !box.isNull, box.width > 0 else { return nil }
        // The slot's end less the glyph's own advance: where its origin stands
        // (a collapsed marker's kern can sit in front of it). The letter's
        // kern is not in the slot: a heading's would put the ink too far right.
        let origin = slot.maxX - (letter.string as NSString).size(withAttributes: [.font: font]).width
        return CGRect(x: origin + box.minX, y: slot.minY, width: box.width, height: slot.height)
    }

    /// The ink of the first drawn letter of the selection on the start's
    /// row, past syntax the styler hides.
    private func firstInk(from: Int, before to: Int, near caret: CGRect) -> CGRect? {
        var at = from
        while at < to, at < textStorage.length {
            let font = textStorage.attribute(.font, at: at, effectiveRange: nil) as? UIFont
            if (font?.pointSize ?? 0) > 1 { break }
            at += 1
        }
        guard at < to, let ink = inkRect(at: at), Self.sameRow(ink, caret) else { return nil }
        return ink
    }

    private func leftToRight(at position: UITextPosition) -> Bool {
        baseWritingDirection(for: position, in: .forward) != .rightToLeft
    }

    private static func sameRow(_ ink: CGRect, _ caret: CGRect) -> Bool {
        caret.midY >= ink.minY && caret.midY <= ink.maxY
    }
}
