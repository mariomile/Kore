import AppKit
import XCTest
@testable import Kore_Native

/// A named web link reads as Tauri's Mention: a round pill with the site's
/// icon before the words, in the text's ink. Words that are the address, a
/// heading's link and a private note's icons stay as they were.
@MainActor final class LinkMentionTests: XCTestCase {
    private func styled(_ note: String, previews: Bool = true) -> NSTextStorage {
        let styler = MacMarkdownStyler()
        styler.previewsAllowed = previews
        let storage = NSTextStorage()
        storage.delegate = styler
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: note)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        return storage
    }

    /// A dynamic colour as light mode draws it.
    private func resolved(_ color: NSColor) -> CGColor? {
        var out: CGColor?
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance { out = color.cgColor }
        return out
    }

    private func at(_ note: String, _ needle: String) -> Int { (note as NSString).range(of: needle).location }

    func testANamedWebLinkIsAMentionPill() throws {
        let note = "first line\n\nSee [Linear](https://linear.app) today"
        let storage = styled(note)
        let label = at(note, "Linear")
        let mention = try XCTUnwrap(storage.attribute(.macMention, at: label, effectiveRange: nil) as? MacMention)
        XCTAssertEqual(mention.href, "https://linear.app")
        XCTAssertEqual(mention.letter, "L")
        XCTAssertEqual(storage.attribute(.macChip, at: label, effectiveRange: nil) as? Int, MacChip.mention.rawValue)
        let ink = try XCTUnwrap(storage.attribute(.foregroundColor, at: label, effectiveRange: nil) as? NSColor)
        XCTAssertEqual(resolved(ink), resolved(MacTokens.ns(.text)), "the text's ink, not the accent")
        let room = try XCTUnwrap(storage.attribute(.kern, at: label - 2, effectiveRange: nil) as? CGFloat)
        XCTAssertEqual(room, MacMention.lead + MacMention.outside, accuracy: 0.5, "room for the icon tile, on the space before the link (plus the body's tracking)")
        XCTAssertEqual(storage.attribute(.macURL, at: label, effectiveRange: nil) as? String, "https://linear.app", "a click still opens it")
    }

    func testAddressWordsAndHeadingsStayPlainLinks() {
        let note = "first line\n\n[linear.app](https://linear.app)\n\n## About [Linear](https://linear.app)\n\nend"
        let storage = styled(note)
        XCTAssertNil(storage.attribute(.macMention, at: at(note, "linear.app]"), effectiveRange: nil))
        XCTAssertNil(storage.attribute(.macMention, at: at(note, "Linear]"), effectiveRange: nil))
    }

    func testAPrivateNoteNeverAsksForSiteIcons() throws {
        let note = "first line\n\nSee [Linear](https://linear.app) today"
        let storage = styled(note, previews: false)
        let mention = try XCTUnwrap(storage.attribute(.macMention, at: at(note, "Linear"), effectiveRange: nil) as? MacMention)
        XCTAssertNil(mention.favicon)
    }
}
