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
}
