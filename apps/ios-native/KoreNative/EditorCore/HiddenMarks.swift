#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

extension NSMutableAttributedString {
    /// Leaves no room for the mark in `range`, which keeps its font and with it
    /// the height of its line: each character gives back its own `width`, the
    /// most it can. TextKit stands a caret halfway through what follows a
    /// character, so with words after the mark its last one is `hidden`
    /// instead, or the caret would stand on their first letter.
    func closeRoom(of range: NSRange, hidden: [NSAttributedString.Key: Any], width: (unichar) -> CGFloat) {
        let text = string as NSString, end = NSMaxRange(range)
        for index in range.location..<end {
            // A tab has no width of its own to give back: `closeTabs`.
            let character = text.character(at: index), room = character == 9 ? 0 : width(character)
            addAttribute(.kern, value: -room, range: NSRange(location: index, length: 1))
        }
        guard range.length > 1, end < text.length, text.character(at: end) != 10, text.character(at: end - 1) != 9 else { return }
        addAttributes(hidden, range: NSRange(location: end - 1, length: 1))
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
