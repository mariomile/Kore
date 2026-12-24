import AppKit
import XCTest
@testable import Kore_Native

/// Paste as Tauri pastes (MacNoteTextView.pasteAsKore), on a private
/// pasteboard so the tests never touch the person's clipboard.
@MainActor final class PasteTests: XCTestCase {
    private var board: NSPasteboard!

    override func setUp() {
        board = NSPasteboard(name: NSPasteboard.Name("kore.tests.\(UUID().uuidString)"))
        board.clearContents()
    }

    override func tearDown() { board.releaseGlobally() }

    private func view(_ text: String, selected: NSRange) -> MacNoteTextView {
        let view = MacNoteTextView(usingTextLayoutManager: true)
        view.isRichText = false
        view.allowsUndo = true
        view.string = text
        view.setSelectedRange(selected)
        return view
    }

    func testAnAddressOverWordsLinksThem() {
        board.setString("https://kore.app/x", forType: .string)
        let text = view("see the docs", selected: NSRange(location: 8, length: 4))
        XCTAssertTrue(text.pasteAsKore(board))
        XCTAssertEqual(text.string, "see the [docs](https://kore.app/x)")
        XCTAssertEqual(text.selectedRange(), NSRange(location: (text.string as NSString).length, length: 0))
    }

    /// Pasted on the empty line right above a divider, words and a link stay
    /// apart from it: right under them `---` would make a heading of them.
    func testWhatIsPastedAboveADividerStaysApartFromIt() {
        for pasted in ["words", "https://kore.app/x"] {
            board.clearContents()
            board.setString(pasted, forType: .string)
            let text = view("a\n\n\n---\n", selected: NSRange(location: 3, length: 0))
            XCTAssertTrue(text.pasteAsKore(board))
            XCTAssertTrue(text.string.hasPrefix("a\n\n"), text.string.debugDescription)
            XCTAssertTrue(text.string.contains(pasted), text.string.debugDescription)
            XCTAssertTrue(text.string.hasSuffix("\n\n---\n"), text.string.debugDescription)
        }
    }

    /// A private note's post is a card with no fetch behind it.
    func testAPrivateNotesPostIsNeverFetched() {
        let post = "https://x.com/kore/status/1868000000000000001"
        for (head, fetched) in [("", true), ("---\nprivate: true\n---\n\n", false)] {
            board.clearContents()
            board.setString(post, forType: .string)
            let text = view(head, selected: NSRange(location: max(0, (head as NSString).length - 1), length: 0))
            var asked = false
            text.onPostCardHead = { _, _, _ in asked = true }
            XCTAssertTrue(text.pasteAsKore(board))
            XCTAssertTrue(text.string.contains(post))
            XCTAssertEqual(asked, fetched, head)
        }
    }

    func testLinesPastedIntoAnItemStayInIt() {
        board.setString("x\ny\nz", forType: .string)
        let text = view("- a", selected: NSRange(location: 3, length: 0))
        XCTAssertTrue(text.pasteAsKore(board))
        XCTAssertEqual(text.string, "- ax\n  y\n  z")
    }

    func testInCodeEverythingIsPlain() {
        board.setString("- [ ] not a task", forType: .string)
        board.setString("<b>bold</b>", forType: .html)
        let text = view("```\n\n```", selected: NSRange(location: 4, length: 0))
        text.inFence = { at in at > 0 && at < 8 }
        XCTAssertTrue(text.pasteAsKore(board))
        XCTAssertEqual(text.string, "```\n- [ ] not a task\n```")
    }

    func testKoresOwnCopyBringsItsMarkdown() {
        board.setString("- [ ] task", forType: NSPasteboard.PasteboardType(RichText.markdownType))
        board.setString("☐ task", forType: .string)
        let text = view("", selected: NSRange(location: 0, length: 0))
        XCTAssertTrue(text.pasteAsKore(board))
        XCTAssertEqual(text.string, "- [ ] task")
    }

    /// Copy and cut write the clipboard the editor was given, never the Mac's
    /// own behind it: the tests that press them count on it.
    func testCopyAndCutWriteTheEditorsClipboard() {
        let markdown = NSPasteboard.PasteboardType(RichText.markdownType)
        let text = view("one **two** three", selected: NSRange(location: 4, length: 7))
        text.clipboard = board
        text.copy(nil)
        XCTAssertEqual(board.string(forType: markdown), "**two**")
        XCTAssertEqual(board.string(forType: .string), "two")
        text.setSelectedRange(NSRange(location: 0, length: 4))
        text.cut(nil)
        XCTAssertEqual(board.string(forType: markdown), "one ")
        XCTAssertEqual(text.string, "**two** three")
    }

    /// With nothing selected both leave every clipboard as it was.
    func testCopyAndCutWithNothingSelectedKeepWhatWasCopied() {
        board.setString("kept", forType: .string)
        let text = view("one two", selected: NSRange(location: 3, length: 0))
        text.clipboard = board
        let general = NSPasteboard.general.changeCount
        text.copy(nil)
        text.cut(nil)
        XCTAssertEqual(board.string(forType: .string), "kept")
        XCTAssertEqual(NSPasteboard.general.changeCount, general, "nor the Mac's own")
        XCTAssertEqual(text.string, "one two")
    }

    func testAWebCopyArrivesAsMarkdown() {
        board.setString("<p><b>Bold</b> and <a href=\"https://kore.app/docs\">a link</a></p>", forType: .html)
        board.setString("Bold and a link", forType: .string)
        let text = view("", selected: NSRange(location: 0, length: 0))
        XCTAssertTrue(text.pasteAsKore(board))
        XCTAssertEqual(text.string, "**Bold** and [a link](https://kore.app/docs)")
    }

    func testAPictureIsSavedAndEmbedded() {
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        board.setData(image.representation(using: .png, properties: [:]), forType: .png)
        let text = view("before", selected: NSRange(location: 6, length: 0))
        var saved: String?
        text.saveFile = { _, name, ownName in saved = name; XCTAssertFalse(ownName); return "attachments/pasted 1.png" }
        XCTAssertTrue(text.pasteAsKore(board))
        XCTAssertEqual(saved, "image.png")
        XCTAssertEqual(text.string, "before\n![](attachments/pasted%201.png)")
    }

    func testAFileFromFinderIsSavedUnderItsNameAndLinked() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Plan (v2).pdf")
        try Data("%PDF".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        board.writeObjects([file as NSURL])
        let text = view("", selected: NSRange(location: 0, length: 0))
        text.saveFile = { _, name, ownName in XCTAssertTrue(ownName); return "assets/" + name }
        XCTAssertTrue(text.pasteAsKore(board))
        XCTAssertEqual(text.string, "[Plan (v2).pdf](assets/Plan%20%28v2%29.pdf)")
    }

    func testAPastedAddressIsOfferedForItsCard() {
        board.setString("https://kore.app/x", forType: .string)
        let text = view("", selected: NSRange(location: 0, length: 0))
        var offered: String?
        text.onPastedLink = { offered = $0 }
        XCTAssertTrue(text.pasteAsKore(board))
        XCTAssertEqual(offered, "https://kore.app/x")
    }

    /// An X post pastes as the share sheet saves it, never `![](url)`: its
    /// first line at once, the whole card in that line's place once read.
    func testAPastedXPostIsItsMarkdownCard() {
        UserDefaults.standard.removeObject(forKey: "links.x")
        board.setString("https://x.com/jack/status/20", forType: .string)
        let text = view("", selected: NSRange(location: 0, length: 0))
        var asked: (url: String, head: String, near: Int)?
        text.onPostCardHead = { asked = ($0, $1, $2) }
        XCTAssertTrue(text.pasteAsKore(board))
        let head = "- [@jack](https://x.com/jack/status/20) [[X posts]]"
        XCTAssertEqual(text.string, head)
        XCTAssertEqual(asked?.url, "https://x.com/jack/status/20")
        XCTAssertEqual(asked?.head, head)
        let card = "- **Jack** [@jack](https://x.com/jack) [21 Mar 2006](https://x.com/jack/status/20) [[X posts]]\n\n  > just setting up my twttr"
        text.placePostCard(card, for: head, near: 0)
        // The caret sat at the head's end, so the card lands with a blank line
        // after it and the caret below: typed words stay out of the quote.
        XCTAssertEqual(text.string, card + "\n\n")
        XCTAssertEqual(text.selectedRange().location, (text.string as NSString).length)
    }

    /// In an empty nested bullet the post's card takes the bullet's place,
    /// as deep (Mario's 2026-12-17 daily: a 2-space item, quote 4 spaces in).
    func testAPostPastedInAnEmptyNestedBulletIsItsCardAsDeep() {
        UserDefaults.standard.removeObject(forKey: "links.x")
        board.setString("https://x.com/jack/status/20", forType: .string)
        let start = "- Reading\n  - "
        let text = view(start, selected: NSRange(location: (start as NSString).length, length: 0))
        var asked: (url: String, head: String, near: Int)?
        text.onPostCardHead = { asked = ($0, $1, $2) }
        XCTAssertTrue(text.pasteAsKore(board))
        let head = "  - [@jack](https://x.com/jack/status/20) [[X posts]]"
        XCTAssertEqual(text.string, "- Reading\n" + head)
        XCTAssertEqual(asked?.head, head)
        let card = "- **Jack** [@jack](https://x.com/jack) [21 Mar 2006](https://x.com/jack/status/20) [[X posts]]\n\n  > just setting up my twttr"
        text.placePostCard(card, for: head, near: asked?.near ?? 0)
        XCTAssertEqual(text.string, "- Reading\n  - **Jack** [@jack](https://x.com/jack) [21 Mar 2006](https://x.com/jack/status/20) [[X posts]]\n\n    > just setting up my twttr\n\n")
    }

    func testAPostCardGoesInTheLinePastedNotAnEditedOne() {
        let head = "- [@jack](https://x.com/jack/status/20) [[X posts]]"
        let text = "\(head) later\n\(head)\nmore\n\(head)" as NSString
        XCTAssertEqual(XPostCard.place(of: head, in: text, near: 60)?.location, (head as NSString).length + 7)
        XCTAssertNil(XPostCard.place(of: head, in: "\(head) later" as NSString, near: 0))
        XCTAssertNil(XPostCard.head("https://stripe.com"))
    }
}
