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
        let text = view.textStorage.string as NSString
        let whole = text.rangeOfComposedCharacterSequence(at: offset)
        guard let p = view.position(from: view.beginningOfDocument, offset: whole.location),
              let q = view.position(from: p, offset: whole.length), let one = view.textRange(from: p, to: q),
              let font = view.textStorage.attribute(.font, at: whole.location, effectiveRange: nil) as? UIFont else { return nil }
        let letter = text.substring(with: whole) as NSString
        let slot = view.firstRect(for: one)
        let advance = letter.size(withAttributes: [.font: font]).width
        // An accented letter reads by its base; an emoji fills its advance.
        var box = CGRect(x: 0, y: 0, width: advance, height: slot.height)
        var chars = [letter.character(at: 0)], glyphs: [CGGlyph] = [0]
        if CTFontGetGlyphsForCharacters(font as CTFont, &chars, &glyphs, 1) {
            box = CTFontGetBoundingRectsForGlyphs(font as CTFont, .horizontal, glyphs, nil, 1)
        }
        // firstRect's end less the advance: where the glyph's origin stands.
        let origin = slot.maxX - advance
        return CGRect(x: origin + box.minX, y: slot.minY, width: box.width, height: slot.height)
    }

    /// The one that draws, of the selection displays UITextView keeps among
    /// its own interactions or those of the view that lays out its text.
    @MainActor
    static func selectionDisplay(in view: UIView) -> UITextSelectionDisplayInteraction? {
        let displays = selectionDisplays(in: view)
        return displays.first(where: \.isActivated) ?? displays.first
    }

    /// Every one of them: a note that took the keys back from a field inside
    /// it keeps its old one beside the new.
    @MainActor
    static func selectionDisplays(in view: UIView, depth: Int = 0) -> [UITextSelectionDisplayInteraction] {
        let own = view.interactions.compactMap { $0 as? UITextSelectionDisplayInteraction }
        return own.isEmpty && depth < 3 ? view.subviews.flatMap { selectionDisplays(in: $0, depth: depth + 1) } : own
    }
}
