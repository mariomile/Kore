#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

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
