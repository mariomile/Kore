#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Puts a line's mark out of sight, without the room it takes.
struct HiddenMarker {
    /// A character's width in each font it stands in, measured once.
    private var widths: [HostFont: [unichar: CGFloat]] = [:]

    /// The mark in `range` keeps the height of a line in `font`: each character
    /// gives back its own width, the most it can. TextKit stands a caret halfway
    /// through what follows a character, so with words after the mark its last
    /// one is `hidden` instead, or the caret would stand on their first letter.
    mutating func hide(_ range: NSRange, of storage: NSMutableAttributedString, in font: HostFont, hidden: [NSAttributedString.Key: Any]) {
        let text = storage.string as NSString, end = NSMaxRange(range)
        storage.addAttributes(hidden.merging([.font: font]) { $1 }, range: range)
        for index in range.location..<end {
            storage.addAttribute(.kern, value: -width(text.character(at: index), in: font), range: NSRange(location: index, length: 1))
        }
        guard range.length > 1, end < text.length, text.character(at: end) != 10, text.character(at: end - 1) != 9 else { return }
        storage.addAttributes(hidden, range: NSRange(location: end - 1, length: 1))
    }

    private mutating func width(_ character: unichar, in font: HostFont) -> CGFloat {
        // A tab has no width of its own to give back: `closeTabs`.
        if character == 9 { return 0 }
        if let known = widths[font]?[character] { return known }
        let width = NSString(characters: [character], length: 1).size(withAttributes: [.font: font]).width
        widths[font, default: [:]][character] = width
        return width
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
