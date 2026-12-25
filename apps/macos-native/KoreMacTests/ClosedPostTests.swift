import AppKit
import XCTest
@testable import Kore_Native

/// A saved X post in the Mac editor is one closed block: the caret passes
/// over it, keys select it before they change it, a click opens what is
/// under the pointer and Edit text changes only its words.
@MainActor final class ClosedPostTests: XCTestCase {
    private static let ada = "- **Ada** [@ada](https://x.com/ada) [8 Dec 2026](https://x.com/ada/status/2001) [[X posts]]\n\n  > First words."
    private static let grace = "- **Grace** [@grace](https://x.com/grace) [9 Dec 2026](https://x.com/grace/status/2002) [[X posts]]\n\n  > Second words.\n  >\n  > ![](photo.png)"
    private static let note = "Above\n\n\(ada)\n\(grace)\n\nBelow\n"

    private var folder: URL!
    private var kept: [AnyObject] = []

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("kore-posts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 4,
                                                 hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("photo.png"))
    }

    override func tearDownWithError() throws {
        kept = []
        try? FileManager.default.removeItem(at: folder)
    }

    /// The note in an editor laid out in a window, the caret on "Below".
    private func editor(_ text: String = ClosedPostTests.note) throws -> MacNoteTextView {
        let styler = MacMarkdownStyler()
        styler.titleFromFirstHeading = false
        styler.imageURL = { [folder] in folder?.appendingPathComponent($0) }
        let view = MacNoteTextView.make()
        view.frame = NSRect(x: 0, y: 0, width: 700, height: 900)
        view.isRichText = false
        view.allowsUndo = true
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        let layout = MacEditorLayout()
        layout.host = view
        view.textLayoutManager?.delegate = layout
        view.textStorage?.delegate = styler
        kept = [styler, layout, window]
        view.string = text
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        view.setSelectedRange(NSRange(location: (text as NSString).range(of: "Below").location, length: 0))
        let manager = try XCTUnwrap(view.textLayoutManager)
        manager.ensureLayout(for: manager.documentRange)
        return view
    }

    /// The card of the post that says `words`, and the bottom of its last line of letters.
    private func card(_ words: String, in view: MacNoteTextView) throws -> (frame: NSRect, letters: CGFloat) {
        let text = view.string as NSString, at = text.range(of: words).location
        let manager = try XCTUnwrap(view.textLayoutManager), content = try XCTUnwrap(manager.textContentManager)
        let place = try XCTUnwrap(content.location(content.documentRange.location, offsetBy: text.lineRange(for: NSRange(location: at, length: 0)).location))
        let fragment = try XCTUnwrap(manager.textLayoutFragment(for: place)), line = try XCTUnwrap(fragment.ownLines.last)
        let frame = try XCTUnwrap(PostBlock.at(at, in: text).flatMap { view.postCard($0) })
        return (frame, fragment.layoutFragmentFrame.minY + view.textContainerOrigin.y + line.typographicBounds.maxY)
    }

    /// A list's items stand close; a card under one keeps the room it has under words.
    func testACardStandsAsFarUnderAListItemAsUnderWords() throws {
        func room(_ above: String) throws -> CGFloat {
            let view = try editor(above + "\n" + Self.ada + "\n\nBelow\n"), card = try card("First words", in: view)
            let manager = try XCTUnwrap(view.textLayoutManager)
            let first = try XCTUnwrap(manager.textLayoutFragment(for: manager.documentRange.location)?.ownLines.last)
            return card.frame.minY - view.textContainerOrigin.y - first.typographicBounds.maxY
        }
        XCTAssertEqual(try room("- An item"), try room("Words"), accuracy: 1)
        XCTAssertEqual(try room("- An item\n"), try room("Words\n"), accuracy: 1, "with an empty line between")
    }

    private func range(_ needle: String, in view: MacNoteTextView) -> NSRange { (view.string as NSString).range(of: needle) }

    private func press(_ view: MacNoteTextView, at point: NSPoint, movedBy distance: CGFloat = 0) throws {
        func event(_ type: NSEvent.EventType, _ point: NSPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                                             windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        view.mouseDown(with: try event(.leftMouseDown, point))
        view.mouseUp(with: try event(.leftMouseUp, NSPoint(x: point.x, y: point.y + distance)))
    }

    /// Without the keyboard AppKit paints a selection grey, through the card
    /// of a selected post. The test's window never has the keyboard.
    func testASelectedPostHasNoHighlightWithoutTheKeyboard() throws {
        let view = try editor(), post = try card("First words", in: view).frame
        let inCard = NSRect(x: post.minX + MacBlock.postPad, y: post.minY + MacBlock.postPad, width: post.width - 2 * MacBlock.postPad, height: post.height - 2 * MacBlock.postPad)
        let below = (view.string as NSString).range(of: "Below")
        let word = try XCTUnwrap(view.window).convertFromScreen(view.firstRect(forCharacterRange: below, actualRange: nil))
        let underBelow = view.convert(word, from: nil)
        let plainCard = try picture(of: inCard, in: view), plainWord = try picture(of: underBelow, in: view)

        let text = view.string as NSString
        view.setSelectedRange(try XCTUnwrap(PostBlock.at(text.range(of: "First words").location, in: text)).range)
        view.showBlockSelection([])
        XCTAssertNotNil(view.selectedPost)
        XCTAssertEqual(try picture(of: inCard, in: view), plainCard, "nothing shows through the card")

        view.setSelectedRange(below)
        view.showBlockSelection([])
        XCTAssertNotEqual(try picture(of: underBelow, in: view), plainWord, "selected words show their highlight again")
    }

    private func picture(of rect: NSRect, in view: NSView) throws -> Data {
        view.needsDisplay = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let map = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: rect))
        view.cacheDisplay(in: rect, to: map)
        return try XCTUnwrap(map.tiffRepresentation)
    }

    /// Asked again, the text names the same posts: VoiceOver sits on one of them.
    func testAPostStaysTheSameElement() throws {
        let view = try editor()
        let posts = { (view.accessibilityChildren() ?? []).compactMap { $0 as? MacPostBylineElement } }
        let first = posts(), again = posts()
        XCTAssertEqual(first.map { $0.accessibilityLabel() }, ["X post by Ada @ada", "X post by Grace @grace"])
        XCTAssertTrue(zip(first, again).allSatisfy { $0 === $1 } && first.count == again.count)
    }

    func testTheCaretPassesOverPosts() throws {
        let view = try editor()
        view.setSelectedRange(NSRange(location: NSMaxRange(range(Self.grace, in: view)) - 4, length: 0))
        XCTAssertEqual(view.selectedRange(), NSRange(location: range(Self.ada, in: view).location - 1, length: 0), "up, over both")
        view.setSelectedRange(NSRange(location: range("**Ada**", in: view).location, length: 0))
        XCTAssertEqual(view.selectedRange(), NSRange(location: NSMaxRange(range(Self.grace, in: view)) + 1, length: 0), "down, over both")
    }

    /// VoiceOver and the flows find a post where its card is.
    func testAPostIsFoundWhereItsCardIs() throws {
        let view = try editor()
        let posts = (view.accessibilityChildren() ?? []).compactMap { $0 as? MacPostBylineElement }
        XCTAssertEqual(posts.count, 2)
        for (element, words) in zip(posts, ["First", "Second"]) {
            let post = try XCTUnwrap(PostBlock.at(range(words, in: view).location, in: view.string as NSString))
            let card = try XCTUnwrap(view.postCard(post)), window = try XCTUnwrap(view.window)
            XCTAssertEqual(element.accessibilityFrame(), window.convertToScreen(view.convert(card, to: nil)))
        }
    }

    func testBackspaceSelectsThenDeletes() throws {
        let view = try editor("Above\n\n\(Self.ada)\nBelow\n")
        view.setSelectedRange(range("Below", in: view))
        view.setSelectedRange(NSRange(location: view.selectedRange().location, length: 0))
        view.deleteBackward(nil)
        XCTAssertEqual(view.selectedRange(), range(Self.ada, in: view))
        view.deleteBackward(nil)
        XCTAssertEqual(view.string, "Above\n\nBelow\n")
    }

    func testTypingOnASelectedPostGoesUnderIt() throws {
        let view = try editor("Above\n\n\(Self.ada)\n")
        XCTAssertTrue(view.selectPost(at: range("Ada", in: view).location))
        view.insertText("Hi", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(view.string, "Above\n\n\(Self.ada)\n\nHi")
        XCTAssertTrue(view.selectPost(at: range("Ada", in: view).location))
        XCTAssertTrue(view.deselectPost())
        XCTAssertEqual(view.selectedRange().length, 0)
    }

    func testAClickOpensWhatIsUnderIt() throws {
        let view = try editor()
        let post = try XCTUnwrap(PostBlock.at(range("Second", in: view).location, in: view.string as NSString))
        let card = try XCTUnwrap(view.postCard(post))
        var opened: [String] = []
        view.onOpenPicture = { opened.append($0) }
        let photo = NSPoint(x: card.minX + MacBlock.padding + 40, y: card.maxY - 60)
        try press(view, at: photo)
        XCTAssertEqual(opened, ["photo.png"], "one click")
        try press(view, at: photo, movedBy: 20)
        XCTAssertEqual(opened, ["photo.png"], "a press that moved is no click")
        XCTAssertEqual(view.post(at: NSPoint(x: card.midX, y: card.minY + 12)), post)
    }

    /// X's logo, top right on the card, is a button of its own on each of two
    /// posts in a row, and is away while Done has its place.
    func testTheLogoIsOnEachPost() throws {
        let view = try editor()
        for words in ["First", "Second"] {
            let post = try XCTUnwrap(PostBlock.at(range(words, in: view).location, in: view.string as NSString))
            let card = try XCTUnwrap(view.postCard(post))
            // 28 across, 16 from the card's edge, in the middle of a byline 48 tall.
            let center = NSPoint(x: card.maxX - 30, y: card.minY + MacBlock.postPad + 24)
            XCTAssertEqual(view.postLogo(at: center), post)
            XCTAssertNil(view.postLogo(at: NSPoint(x: center.x - 16, y: center.y)))
            XCTAssertNil(view.postLogo(at: NSPoint(x: center.x, y: card.maxY - 8)))
            view.hoverLogo(at: center)
            XCTAssertEqual(view.toolTip, "Open on X")
            view.hoverLogo(at: nil)
            XCTAssertNil(view.toolTip)
            view.editWords(ofPostAt: post.range.location)
            XCTAssertNil(view.postLogo(at: center), "Done stands there")
            view.postWords?.finish()
        }
    }

    /// A post saved without its day has only the handle: "Post on X" is the
    /// words of its link, not a day.
    func testAPostWithoutItsDay() throws {
        let line = "- **Ada** [@ada](https://x.com/ada) [Post on X](https://x.com/ada/status/2001) [[X posts]]"
        XCTAssertNil(MacXByline(try XCTUnwrap(EditorSyntax.xBylineParts(line)), avatar: nil).date)
    }

    func testAClickBetweenPostsMakesRoom() throws {
        try clickBetweenPosts(-MacBlock.outer)
    }

    func testTheRoomBetweenPostsReachesIntoTheirCards() throws {
        try clickBetweenPosts(MacBlock.outer / 2)
    }

    /// Clicks `offset` from the lower post's top edge, and writes.
    private func clickBetweenPosts(_ offset: CGFloat) throws {
        let view = try editor()
        let lower = try XCTUnwrap(PostBlock.at(range("Second", in: view).location, in: view.string as NSString))
        let card = try XCTUnwrap(view.postCard(lower))
        try press(view, at: NSPoint(x: card.midX, y: card.minY + offset))
        view.insertText("Hi", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(view.string, "Above\n\n\(Self.ada)\n\nHi\n\(Self.grace)\n\nBelow\n")
    }

    func testAClickOnTheOpenPostOnlyClosesItsWords() throws {
        let view = try editor()
        view.editWords(ofPostAt: range(Self.grace, in: view).location)
        XCTAssertNotNil(view.postWords)
        var opened: [String] = []
        view.onOpenPicture = { opened.append($0) }
        let post = try XCTUnwrap(PostBlock.at(range("Second", in: view).location, in: view.string as NSString))
        let card = try XCTUnwrap(view.postCard(post))
        try press(view, at: NSPoint(x: card.minX + MacBlock.padding + 40, y: card.maxY - 60))
        XCTAssertNil(view.postWords)
        XCTAssertEqual(opened, [])
        XCTAssertEqual(view.string, Self.note)
    }

    func testBackspaceOnTheLineBetweenPostsTakesItAway() throws {
        let view = try editor()
        let lower = try XCTUnwrap(PostBlock.at(range("Second", in: view).location, in: view.string as NSString))
        let card = try XCTUnwrap(view.postCard(lower))
        try press(view, at: NSPoint(x: card.midX, y: card.minY - MacBlock.outer))
        view.deleteBackward(nil)
        XCTAssertEqual(view.string, Self.note)
        XCTAssertEqual(view.selectedRange(), range(Self.ada, in: view))
    }

    /// Words written on the page under a post, then deleted: Backspace gets
    /// back to the post and the note is as it was, its empty lines and its
    /// last newline too.
    func testWordsUnderAPostDeletedLeaveTheNoteAsItWas() throws {
        for after in ["", "\n", "\n\n- [ ] Call the harbour\n", "\n- [ ] Call the harbour\n", "\n\n\nBelow\n"] {
            let view = try editor("Above\n\n\(Self.ada)\(after)"), before = view.string
            let post = try XCTUnwrap(PostBlock.at(range("Ada", in: view).location, in: before as NSString))
            func type(_ keys: String) { for key in keys { view.insertText(String(key), replacementRange: NSRange(location: NSNotFound, length: 0)) } }
            func backspace(_ times: Int) { for _ in 0..<times { view.doCommand(by: #selector(NSResponder.deleteBackward(_:))) } }
            for keys in ["", "Hi there"] {
                view.writeUnder(post)
                type(keys)
                backspace(keys.count + 1)
                XCTAssertEqual(view.string, before, "\(keys.debugDescription) typed, before \(after.debugDescription)")
                XCTAssertEqual(view.selectedRange(), post.range, "the post is selected, before \(after.debugDescription)")
            }
            // Typed on the selected post, the words go under it: the same.
            type("Hi")
            backspace(3)
            XCTAssertEqual(view.string, before, "typed on the post, before \(after.debugDescription)")
        }
    }

    func testNothingIsSelectedWhileAPostsWordsAreOpen() throws {
        let view = try editor(), post = range(Self.ada, in: view)
        view.setSelectedRange(post)
        view.editWords(ofPostAt: post.location)
        XCTAssertEqual(view.selectedRange().length, 0, "AppKit would paint it grey under the card")
        let field = try XCTUnwrap(view.postWords?.views.first as? PostWordsField)
        field.insertText(" More.", replacementRange: field.selectedRange())
        view.postWords?.finish()
        let grown = NSRange(location: post.location, length: post.length + 6)
        XCTAssertEqual(view.selectedRange(), grown, "the post is selected again, whole")
        view.editWords(ofPostAt: post.location)
        view.postWords?.finish()
        XCTAssertEqual(view.selectedRange(), grown, "also when nothing changed")
    }

    func testEditTextChangesOnlyTheWords() throws {
        let view = try editor()
        view.editWords(ofPostAt: range(Self.ada, in: view).location)
        let field = try XCTUnwrap(view.postWords?.views.first as? PostWordsField)
        XCTAssertEqual(field.string, "First words.")
        XCTAssertGreaterThan(field.frame.height, 20)
        field.insertText(" More.\nAnd more.", replacementRange: field.selectedRange())
        view.postWords?.finish()
        XCTAssertNil(view.postWords)
        XCTAssertEqual(view.string, Self.note.replacingOccurrences(of: "  > First words.", with: "  > First words. More.\n  > And more."))
        view.undoManager?.undo()
        XCTAssertEqual(view.string, Self.note, "one step of Undo")
        view.undoManager?.redo()
        view.editWords(ofPostAt: range(Self.ada, in: view).location)
        (view.postWords?.views.first as? PostWordsField)?.string = " "
        view.postWords?.finish()
        XCTAssertTrue(view.string.contains("First words. More."), "a post is never left without words")
    }
}
