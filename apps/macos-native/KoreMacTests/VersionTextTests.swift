import SwiftUI
import XCTest
@testable import Kore_Native

/// A version on its page: what is drawn as wide as the column is no wider
/// than the narrow page it stands in.
@MainActor final class VersionTextTests: XCTestCase {
    func testAPostsCardEndsWhereItsNarrowPageDoes() throws {
        let post = "![](https://x.com/kore/status/1868000000000000001)<!-- {\"snapshot\":{\"kind\":\"x-post\",\"data\":{\"id\":\"1868000000000000001\",\"author\":{\"name\":\"Ada\",\"handle\":\"ada\"},\"body\":[{\"type\":\"text\",\"text\":\"Words of the post.\"}]}}} -->"
        let host = NSHostingView(rootView: VersionText(diff: NoteVersions.diff(before: nil, after: "# Post\n\n\(post)\n"), isPrivate: true))
        host.frame = NSRect(x: 0, y: 0, width: 440, height: 400)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for width in [440, 380] as [CGFloat] {
            window.setContentSize(NSSize(width: width, height: 400))
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let text = try XCTUnwrap(textView(in: host)), storage = try XCTUnwrap(text.textStorage)
            var card: MacPostEmbed?
            storage.enumerateAttribute(.macPost, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
                card = card ?? value as? MacPostEmbed
            }
            XCTAssertEqual(try XCTUnwrap(card, "the post is a card").size.width, width - 2 * MacTokens.space8, accuracy: 0.5, "its right edge is on the page")
        }
    }

    private func textView(in view: NSView) -> MacNoteTextView? {
        view as? MacNoteTextView ?? view.subviews.lazy.compactMap { self.textView(in: $0) }.first
    }
}
