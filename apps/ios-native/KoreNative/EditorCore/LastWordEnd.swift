#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

extension NSTextLineFragment {
    /// Where its last word ends: what follows it (a pill, an arrow) stands
    /// clear of trailing spaces and the paragraph's newline.
    var lastWordEnd: CGFloat {
        let text = attributedString.string as NSString
        var end = min(characterRange.upperBound, text.length)
        while end > characterRange.location, let scalar = UnicodeScalar(text.character(at: end - 1)),
              CharacterSet.whitespacesAndNewlines.contains(scalar) { end -= 1 }
        return typographicBounds.minX + locationForCharacter(at: end).x
    }
}
