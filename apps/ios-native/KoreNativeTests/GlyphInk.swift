import CoreText
import UIKit
@testable import Kore_Native

/// What the tests measure a selection's handles against, worked out apart
/// from the app's own code: the ink a character's glyph puts on the page,
/// and UIKit's interaction that draws the selection.
enum GlyphInk {
    /// The drawn ink of the character at `offset`, in the view's coordinates:
    /// its glyph's bounding box set at where TextKit lays the character.
    @MainActor
    static func rect(_ view: NoteTextView, at offset: Int) -> CGRect? {
        guard let p = view.position(from: view.beginningOfDocument, offset: offset),
              let q = view.position(from: p, offset: 1), let one = view.textRange(from: p, to: q),
              let font = view.textStorage.attribute(.font, at: offset, effectiveRange: nil) as? UIFont else { return nil }
        let ch = (view.textStorage.string as NSString).substring(with: NSRange(location: offset, length: 1))
        var chars = Array(ch.utf16), glyphs = [CGGlyph](repeating: 0, count: chars.count)
        guard CTFontGetGlyphsForCharacters(font as CTFont, &chars, &glyphs, chars.count) else { return nil }
        let box = CTFontGetBoundingRectsForGlyphs(font as CTFont, .horizontal, glyphs, nil, 1)
        let slot = view.firstRect(for: one)
        // The glyph's own advance and the tracking set after it: firstRect's
        // end less both is where the glyph's origin stands.
        var advances = [CGSize](repeating: .zero, count: glyphs.count)
        CTFontGetAdvancesForGlyphs(font as CTFont, .horizontal, glyphs, &advances, glyphs.count)
        let kern = view.textStorage.attribute(.kern, at: offset, effectiveRange: nil) as? CGFloat ?? 0
        let origin = slot.maxX - advances.reduce(0) { $0 + $1.width } - kern
        return CGRect(x: origin + box.minX, y: slot.minY, width: box.width, height: slot.height)
    }

    /// UITextView keeps its selection display among its own interactions or
    /// those of the view that lays out its text.
    @MainActor
    static func selectionDisplay(in view: UIView) -> UITextSelectionDisplayInteraction? {
        func search(_ node: UIView, depth: Int) -> UITextSelectionDisplayInteraction? {
            if let found = node.interactions.lazy.compactMap({ $0 as? UITextSelectionDisplayInteraction }).first { return found }
            guard depth < 3 else { return nil }
            for sub in node.subviews { if let found = search(sub, depth: depth + 1) { return found } }
            return nil
        }
        return search(view, depth: 0)
    }
}
