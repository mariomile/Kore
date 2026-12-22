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
    /// bars keep off the selected letters' ink. Inside a word the gap between
    /// two letters is narrower than a bar: it stands in the gap's middle.
    func handleEdges(for range: UITextRange, start: CGRect, end: CGRect) -> (start: CGRect, end: CGRect) {
        var start = start, end = end
        let from = offset(from: beginningOfDocument, to: range.start)
        let to = offset(from: beginningOfDocument, to: range.end)
        let length = textStorage.length
        guard from >= 0, from < to, to <= length else { return (start, end) }
        if leftToRight(at: range.start), let first = ink(.first, in: from..<to, onRowOf: start) {
            let before = ink(.last, in: 0..<from, onRowOf: start, ofAWord: true)
            let bar = Self.barCenter(from: first.minX, awayFrom: before?.maxX, side: -1, width: start.width)
            start.origin.x = before == nil ? min(start.minX, bar - start.width / 2) : bar - start.width / 2
        }
        if leftToRight(at: range.end), let last = ink(.last, in: from..<to, onRowOf: end) {
            let after = ink(.first, in: to..<length, onRowOf: end, ofAWord: true)
            let bar = Self.barCenter(from: last.maxX, awayFrom: after?.minX, side: 1, width: end.width)
            end.origin.x = after == nil ? max(end.minX, bar) : bar
        }
        return (start, end)
    }

    /// The middle of a bar beside the selected letter whose ink ends at
    /// `ink`: clear of it on `side`, or halfway to the `other` letter's ink
    /// where the two leave no room for the bar.
    private static func barCenter(from ink: CGFloat, awayFrom other: CGFloat?, side: CGFloat, width: CGFloat) -> CGFloat {
        let clear = ink + side * (handleClearance + width / 2)
        guard let other else { return clear }
        let middle = (ink + other) / 2
        return side < 0 ? max(clear, middle) : min(clear, middle)
    }

    /// The drawn ink of the character at `offset` (an emoji or an accented
    /// letter whole), in the view's coordinates: its glyphs' bounding box
    /// where TextKit sets it. Nil for a space, a break, an attachment, or
    /// syntax the styler hides.
    func inkRect(at offset: Int) -> CGRect? {
        guard offset >= 0, offset < textStorage.length else { return nil }
        let text = textStorage.string as NSString
        let whole = text.rangeOfComposedCharacterSequence(at: offset)
        let letter = text.substring(with: whole)
        guard letter != "\u{FFFC}", !letter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let font = textStorage.attribute(.font, at: whole.location, effectiveRange: nil) as? UIFont, font.pointSize > 1,
              let p = position(from: beginningOfDocument, offset: whole.location), let q = position(from: p, offset: whole.length),
              let one = textRange(from: p, to: q) else { return nil }
        let slot = firstRect(for: one)
        guard slot.width.isFinite, slot.width > 0 else { return nil }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: letter, attributes: [.font: font]))
        let advance = CTLineGetTypographicBounds(line, nil, nil, nil)
        var box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        // An emoji is a picture, not an outline: it fills its slot.
        let drawn = CTFontCreateForString(font as CTFont, letter as CFString, CFRange(location: 0, length: whole.length))
        if box.isNull || box.width <= 0 || CTFontGetSymbolicTraits(drawn).contains(.traitColorGlyphs) { box = CGRect(x: 0, y: 0, width: advance, height: slot.height) }
        // The slot's end less the glyph's own advance: where its origin stands
        // (a collapsed marker's kern can sit in front of it). The letter's
        // kern is not in the slot: a heading's would put the ink too far right.
        return CGRect(x: slot.maxX - advance + box.minX, y: slot.minY, width: box.width, height: slot.height)
    }

    private enum End { case first, last }

    /// The ink of the first or last character drawn in `range`, past syntax
    /// the styler hides, when it stands on the caret's row. `ofAWord`: only a
    /// letter or digit. A mark beside the selection (the `**` shown on the
    /// caret's line, a bracket, a stop) gives way to the selected letter.
    private func ink(_ end: End, in range: Range<Int>, onRowOf caret: CGRect, ofAWord: Bool = false) -> CGRect? {
        guard !range.isEmpty else { return nil }
        var at: Int?
        // By runs, not characters: a folded section is one hidden run.
        let options: NSAttributedString.EnumerationOptions = end == .first
            ? .longestEffectiveRangeNotRequired : [.reverse, .longestEffectiveRangeNotRequired]
        textStorage.enumerateAttributes(in: NSRange(range), options: options) { style, run, stop in
            // A list's own marker is hidden in the body font, only clear.
            guard let font = style[.font] as? UIFont, font.pointSize > 1, style[.foregroundColor] as? UIColor != UIColor.clear else { return }
            at = end == .first ? run.location : NSMaxRange(run) - 1
            stop.pointee = true
        }
        if ofAWord, let at {
            let text = textStorage.string as NSString
            guard text.substring(with: text.rangeOfComposedCharacterSequence(at: at)).first.map({ $0.isLetter || $0.isNumber }) == true else { return nil }
        }
        guard let at, let ink = inkRect(at: at), caret.midY >= ink.minY, caret.midY <= ink.maxY else { return nil }
        return ink
    }

    private func leftToRight(at position: UITextPosition) -> Bool {
        baseWritingDirection(for: position, in: .forward) != .rightToLeft
    }
}
