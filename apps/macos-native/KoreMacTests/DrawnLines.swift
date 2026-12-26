import AppKit
import XCTest
@testable import Kore_Native

extension MacNoteTextView {
    /// Each drawn line of the note on the page: its place, and whether it is the title's.
    func drawnLines() throws -> [(rect: NSRect, isTitle: Bool)] {
        let manager = try XCTUnwrap(textLayoutManager), content = try XCTUnwrap(manager.textContentManager)
        let text = string as NSString, styler = try XCTUnwrap(self.styler)
        let title = MacMarkdownStyler.titleLine(text)
        let hidden = MacMarkdownStyler.frontmatterRange(text).map(NSMaxRange) ?? 0
        var found: [(NSRect, Bool)] = []
        manager.enumerateTextLayoutFragments(from: content.documentRange.location, options: [.ensuresLayout, .ensuresExtraLineFragment]) { fragment in
            let start = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
            for line in fragment.textLineFragments {
                let isEmptyLast = line.characterRange.length == 0 && fragment.textLineFragments.count > 1
                // The frontmatter is not drawn; the empty line hung on its end is.
                if start < hidden, !isEmptyLast { continue }
                var place = line.typographicBounds
                if isEmptyLast, let own = fragment.emptyLastLine(height: styler.lineHeight) { (place.origin.y, place.size.height) = (own.minY, own.maxY - own.minY) }
                let rect = place.offsetBy(dx: textContainerOrigin.x + fragment.layoutFragmentFrame.minX,
                                          dy: textContainerOrigin.y + fragment.layoutFragmentFrame.minY)
                found.append((rect, start == title?.location && !isEmptyLast))
            }
            return true
        }
        return found
    }
}
