#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Where the caret may stand and how it is drawn, on the TextKit 1 engine.
enum CaretRules {
    /// The system's caret for `offset`, made as tall as the text it stands
    /// in and set on its baseline: a line's extra room stays above it. On
    /// the empty last line it is where a body line's words will go. `origin`
    /// is the text container's, in the view.
    static func rect(_ system: CGRect, at offset: Int, origin: CGPoint, layout: KoreLayoutManager) -> CGRect {
        guard let storage = layout.textStorage, let container = layout.textContainers.first else { return system }
        let length = storage.length
        let keyline = origin.x + container.lineFragmentPadding
        var rect = system
        if length == 0 || (offset == length && storage.mutableString.character(at: length - 1) == 10) {
            if length > 0 { layout.ensureLayout(forCharacterRange: NSRange(location: length - 1, length: 1)) }
            let last = layout.extraLineFragmentRect
            let body = layout.theme.body
            rect.size.height = body.textHeight
            rect.origin = CGPoint(x: keyline, y: (last.height > 0 ? origin.y + last.maxY : system.maxY) - body.textHeight)
            return rect
        }
        var index = min(max(0, offset), length - 1)
        guard var line = layout.line(at: index) else { return system }
        // At the end of a wrapped line the system draws it there, not at
        // the start of the next one.
        if index > 0, index == offset, system.midY < origin.y + line.rect.minY, let above = layout.line(at: index - 1) {
            index -= 1
            line = above
        }
        let font = storage.attribute(.font, at: index, effectiveRange: nil) as? PFont ?? layout.theme.body
        rect.size.height = font.textHeight
        rect.origin.y = origin.y + line.baseline - font.ascender
        if line.isEmpty {
            let style = storage.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle
            rect.origin.x = keyline + (style?.firstLineHeadIndent ?? 0)
        } else if index == offset, let shown = firstShown(from: index, in: storage) {
            // Before hidden syntax (a list marker at the line's start): the
            // system places a caret by a glyph that is not there. It stands
            // where the first letter after the syntax is drawn, as on the
            // other side of it, centred on the letter's edge as the system
            // centres every caret.
            let glyph = layout.glyphIndexForCharacter(at: shown)
            let edge = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).minX
            rect.origin.x = origin.x + edge - rect.width / 2
        }
        return rect
    }

    /// The first character at or after `index` that shows, when `index`
    /// itself is hidden and something on its line shows after it.
    private static func firstShown(from index: Int, in storage: NSTextStorage) -> Int? {
        var run = NSRange()
        guard storage.attribute(.koreHidden, at: index, longestEffectiveRange: &run, in: NSRange(location: 0, length: storage.length)) != nil else { return nil }
        let end = NSMaxRange(run)
        guard end < storage.length else { return nil }
        let c = storage.mutableString.character(at: end)
        return c == 10 || c == 13 || c == 0x2029 ? nil : end
    }

    /// `offset`, or the end of the hidden run it falls inside, on the side
    /// the caret was going: between two hidden characters it would stand
    /// still under an arrow key, and typing would split the syntax.
    static func outOfHidden(_ offset: Int, from previous: Int?, in text: NSAttributedString) -> Int {
        guard offset > 0, offset < text.length, text.attribute(.koreHidden, at: offset - 1, effectiveRange: nil) != nil else { return offset }
        var run = NSRange()
        guard text.attribute(.koreHidden, at: offset, longestEffectiveRange: &run, in: NSRange(location: 0, length: text.length)) != nil else { return offset }
        return offset >= previous ?? 0 ? NSMaxRange(run) : run.location
    }
}
