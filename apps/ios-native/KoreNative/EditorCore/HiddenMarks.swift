#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

extension NSMutableAttributedString {
    /// Leaves no room for the marks in `range`, which keep a font of full
    /// height; `width` is a character's own. The first of them gives back the
    /// room of all: TextKit stands a caret halfway through what follows a
    /// character, so room given back by the last one would put the caret on
    /// the first letter of the words.
    func closeRoom(of range: NSRange, width: (unichar) -> CGFloat) {
        let text = string as NSString
        addAttribute(.kern, value: 0, range: range)
        var first = range.location, room: CGFloat = 0
        for index in range.location...NSMaxRange(range) {
            // A tab has no width of its own to give back: `closeTabs`.
            if index < NSMaxRange(range), text.character(at: index) != 9 {
                room += width(text.character(at: index))
                continue
            }
            if index > first { addAttribute(.kern, value: -room, range: NSRange(location: first, length: 1)) }
            (first, room) = (index + 1, 0)
        }
    }
}

extension NSMutableParagraphStyle {
    /// Leaves no room for the tabs among the `lead` a line starts with, out of
    /// sight. A hidden tab still jumps to the next tab stop: each gets one
    /// right where the line starts, and the tabs after them keep theirs.
    func closeTabs(in lead: String) {
        let tabs = lead.utf16.count { $0 == 9 }
        guard tabs > 0 else { return }
        tabStops = (1...tabs).map { NSTextTab(textAlignment: .left, location: firstLineHeadIndent + CGFloat($0) * 0.1) }
        defaultTabInterval = 28
    }
}
