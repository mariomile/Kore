import AppKit
import XCTest
@testable import Kore_Native

/// A ` ```embed ` fence reads as Tauri draws it (embedded-media.tsx): a link
/// is the page's card, raw HTML a row that loads nothing until Show, and in a
/// private note both are a lock row. The caret inside shows the fence as typed.
@MainActor final class EmbedFenceTests: XCTestCase {
    private let note = "# Embeds\n\n```embed\nhttps://example.com/page\n```\n\nAfter.\n\n```embed\n<div>widget</div>\n```\n\n```embed\nnot a link\nor two\n```\n"

    private func styled(_ text: String) -> (MacMarkdownStyler, NSTextStorage) {
        let styler = MacMarkdownStyler()
        let storage = NSTextStorage()
        storage.delegate = styler
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: text)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        return (styler, storage)
    }

    private func at(_ storage: NSTextStorage, _ needle: String) -> Int {
        (storage.string as NSString).range(of: needle).location
    }

    private func block(_ storage: NSTextStorage, at needle: String) -> MacEmbedBlock? {
        storage.attribute(.macEmbed, at: at(storage, needle), effectiveRange: nil) as? MacEmbedBlock
    }

    func testALinkFenceIsThePagesCard() {
        let (_, storage) = styled(note)
        let line = at(storage, "```embed\nhttps")
        XCTAssertEqual(storage.attribute(.macCard, at: line, effectiveRange: nil) as? String, "https://example.com/page", "the link's card on the fence's first line")
        XCTAssertEqual(storage.attribute(.macURL, at: line, effectiveRange: nil) as? String, "https://example.com/page", "a click opens the page")
        let style = storage.attribute(.paragraphStyle, at: at(storage, "https://example"), effectiveRange: nil) as? NSParagraphStyle
        XCTAssertLessThan(style?.maximumLineHeight ?? 99, 1, "the address line folds under the card")
    }

    func testAnHTMLFenceIsARowThatShowsNothingUntilAsked() throws {
        let (_, storage) = styled(note)
        let card = try XCTUnwrap(block(storage, at: "```embed\n<div>"))
        guard case .html = card.kind else { return XCTFail("an HTML card") }
        XCTAssertEqual(card.body, "<div>widget</div>")
        XCTAssertEqual(card.height, MacEmbedBlock.noticeHeight, "a row, not a frame, until Show")
        XCTAssertNil(block(storage, at: "```embed\nnot"), "a malformed fence stays code")
    }

    func testShowGrowsTheRowIntoItsFrame() throws {
        let (styler, storage) = styled(note)
        let card = try XCTUnwrap(block(storage, at: "```embed\n<div>"))
        styler.embedMeasured(card, height: HTMLCardFit.standard, in: storage)
        XCTAssertTrue(block(storage, at: "```embed\n<div>") === card, "the card on screen stays")
        let style = storage.attribute(.paragraphStyle, at: at(storage, "```embed\n<div>"), effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(style?.minimumLineHeight, HTMLCardFit.standard)
    }

    /// A block picked at the note's end leaves the caret on the line under it.
    func testTheCaretUnderAFenceLeavesItsCard() {
        let (styler, storage) = styled("One.\n\n```embed\n<div>widget</div>\n```")
        styler.moveCaret(to: storage.length, in: storage)
        XCTAssertNil(block(storage, at: "```embed"), "at the end of its last line the caret is in it")
        storage.replaceCharacters(in: NSRange(location: storage.length, length: 0), with: "\n")
        styler.moveCaret(to: storage.length, in: storage)
        XCTAssertNotNil(block(storage, at: "```embed"), "on the line under it, it is not")
    }

    func testAPrivateNoteLocksBothKinds() throws {
        let (_, storage) = styled("---\nprivate: true\n---\n" + note + "\nhttps://example.com/alone\n")
        for needle in ["```embed\nhttps", "```embed\n<div>"] {
            let card = try XCTUnwrap(block(storage, at: needle), needle)
            guard case .locked = card.kind else { return XCTFail("a lock row for \(needle)") }
            XCTAssertNil(storage.attribute(.macCard, at: at(storage, needle), effectiveRange: nil), "no page card")
        }
        XCTAssertNil(storage.attribute(.macCard, at: at(storage, "https://example.com/alone"), effectiveRange: nil), "a bare address stays a link: its card would ask the page")
    }

    /// The note menu's Make private, another device or the frontmatter typed by hand.
    func testANoteMadePrivateWhileOpenLocksAShownEmbed() throws {
        let (styler, storage) = styled("---\nprivate: false\n---\n" + note)
        let card = try XCTUnwrap(block(storage, at: "```embed\n<div>"))
        card.show()
        var withdrawn = false
        card.onWithdraw = { withdrawn = true }
        storage.replaceCharacters(in: (storage.string as NSString).range(of: "false"), with: "true")
        let locked = try XCTUnwrap(block(storage, at: "```embed\n<div>"))
        guard case .locked = locked.kind else { return XCTFail("a lock row at once") }
        XCTAssertTrue(withdrawn, "the page on screen goes, in a hidden tab too")
        XCTAssertFalse(styler.previewsAllowed)
        storage.replaceCharacters(in: (storage.string as NSString).range(of: "true"), with: "false")
        XCTAssertEqual(block(storage, at: "```embed\n<div>")?.shown, false, "public again, it asks again")
    }

    /// The closing `---` typed last makes the block above it frontmatter.
    func testClosingTheFrontmatterReadsItsPrivacy() {
        let (styler, storage) = styled("---\nprivate: true\n\n# Embeds\n")
        XCTAssertTrue(styler.previewsAllowed, "never closed: it is the body")
        storage.replaceCharacters(in: NSRange(location: at(storage, "\n# Embeds"), length: 0), with: "---\n")
        XCTAssertFalse(styler.previewsAllowed)
    }

    /// An earlier version comes without its frontmatter, in a view that lays no cards.
    func testAnEarlierVersionOfAPrivateNoteAsksForNothing() {
        let styler = MacMarkdownStyler()
        styler.drawsCards = false
        styler.isPrivateExcerpt = true
        let storage = NSTextStorage()
        storage.delegate = styler
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: note + "\nhttps://example.com/alone\n")
        for needle in ["```embed\nhttps", "https://example.com/alone"] {
            XCTAssertNil(storage.attribute(.macCard, at: at(storage, needle), effectiveRange: nil), needle)
        }
        XCTAssertNil(block(storage, at: "```embed\n<div>"), "the fence as typed, not a gap")
        XCTAssertNil(MacPostEmbed.make("![](https://www.youtube.com/watch?v=dQw4w9WgXcQ)", column: 600, indent: 0, remote: false), "no saved snapshot, nothing asked")
    }

    func testTwoFencesWithTheSameTextAreTwoCards() throws {
        let fence = "```embed\n<div>widget</div>\n```"
        let (styler, storage) = styled("first\n\n" + fence + "\n\nbetween\n\n" + fence)
        let first = try XCTUnwrap(block(storage, at: "```embed"))
        let last = (storage.string as NSString).range(of: "```embed", options: .backwards).location
        let second = try XCTUnwrap(storage.attribute(.macEmbed, at: last, effectiveRange: nil) as? MacEmbedBlock)
        XCTAssertFalse(first === second, "each fence keeps its own card")
        styler.embedMeasured(second, height: HTMLCardFit.standard, in: storage)
        XCTAssertEqual(first.height, MacEmbedBlock.noticeHeight, "Show on one leaves the other a row")
    }

    func testANoteOpenedAgainAsksAgain() throws {
        let (_, opened) = styled(note)
        try XCTUnwrap(block(opened, at: "```embed\n<div>")).show()
        let (_, again) = styled(note)
        XCTAssertEqual(block(again, at: "```embed\n<div>")?.shown, false)
    }

    func testTheCaretInsideShowsTheFence() {
        let (styler, storage) = styled(note)
        styler.moveCaret(to: at(storage, "https://example"), in: storage)
        XCTAssertNil(storage.attribute(.macCard, at: at(storage, "```embed\nhttps"), effectiveRange: nil), "the address, to edit")
        styler.moveCaret(to: at(storage, "<div>"), in: storage)
        XCTAssertNil(block(storage, at: "```embed\n<div>"), "the markup, to edit")
        styler.moveCaret(to: 0, in: storage)
        XCTAssertNotNil(block(storage, at: "```embed\n<div>"), "the row again")
    }
}
