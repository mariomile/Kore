import XCTest
@testable import Kore_Native

/// A post saved from X: one card that ends under its last line whatever
/// ends it, its headings read as headings however long it is.
@MainActor
final class SavedPostTests: XCTestCase {
    private let byline = "- ![|40](assets/face.png) **Ada** [@ada](https://x.com/ada) [8 Dec 2026](https://x.com/ada/status/2001) [[X posts]]\n\n"

    /// A vault with a few pictures, and an editor on `text`.
    private func editor(_ text: String) throws -> EditorHarness {
        let h = EditorHarness(raw: text, selection: NSRange(location: 0, length: 0))
        let assets = h.root.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 700), format: format).pngData { UIColor.white.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 600, height: 700)) }
        try png.write(to: assets.appendingPathComponent("page.png"))
        try png.write(to: assets.appendingPathComponent("face.png"))
        let tall = UIGraphicsImageRenderer(size: CGSize(width: 1000, height: 1370), format: format).pngData { UIColor.white.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 1000, height: 1370)) }
        try tall.write(to: assets.appendingPathComponent("tall.png"))
        // Found now that they are in the vault.
        NotificationCenter.default.post(name: AttachmentNames.built, object: nil)
        EditorHarness.spin(0.1)
        h.view.fill?.styleAll()
        h.view.layoutIfNeeded()
        h.view.textLayoutManager!.ensureLayout(for: h.view.textLayoutManager!.documentRange)
        return h
    }

    private func fragments(_ h: EditorHarness) -> [MarkerFragment] {
        var out: [MarkerFragment] = []
        let layout = h.view.textLayoutManager!
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: [.ensuresLayout, .ensuresExtraLineFragment]) {
            if let f = $0 as? MarkerFragment { out.append(f) }
            return true
        }
        return out
    }

    func testTheCardEndsUnderItsLastPicture() throws {
        for tail in ["", "\n", "\n\n", "\nAfter it.\n"] {
            let h = try editor(byline + "  > Words of the post.\n  >\n  > ![](assets/page.png)" + tail)
            let last = try XCTUnwrap(fragments(h).last { $0.card?.last == true }, "a card, ending \(tail.debugDescription)")
            let picture = try XCTUnwrap(last.imageFrames.first?.rect, "its picture, ending \(tail.debugDescription)")
            let bottom = last.cardHeight(last.card!)
            XCTAssertGreaterThanOrEqual(bottom, picture.maxY + Tokens.space4 - 1, "the picture sits inside, ending \(tail.debugDescription)")
            XCTAssertLessThanOrEqual(bottom, picture.maxY + Tokens.space4 * 2 + Tokens.space2, "no empty room under it, ending \(tail.debugDescription)")
            h.tearDown()
        }
    }

    /// Words pasted in a post or right under it go on a line of their own, and
    /// Undo gives the note back as it was, however many steps it has.
    func testUndoTakesBackWordsPastedUnderAPost() throws {
        let post = byline + "  > Words of the post.\n"
        for (text, caret) in [(post, (post as NSString).length), (post, (post as NSString).length - 3), (post + "\nAfter it.\n", (post as NSString).length)] {
            for pasted in ["pasted", "two\nlines"] {
                let h = try editor(text)
                defer { h.tearDown() }
                h.caret(caret)
                h.paste(pasted)
                XCTAssertTrue(h.text.hasPrefix(post + "\n" + pasted), "on a line of its own: \(h.marked.debugDescription)")
                var steps = 0
                while h.view.undoManager?.canUndo == true, steps < 5 { h.undo(); steps += 1 }
                XCTAssertEqual(h.text, text, "\(pasted.debugDescription) at \(caret) taken back")
            }
        }
    }

    /// Whatever puts words in or takes them out with the caret in a post, the
    /// words and the post are both there, and Undo gives the note back.
    func testWordsAndPostsSurviveEveryWayIn() throws {
        let post = byline + "  > Words of the post.\n", text = "Above it.\n\n" + post + "\nAfter it.\n"
        let whole = text as NSString, inside = whole.range(of: "of the post"), after = whole.range(of: "After")
        let words: [(String, (EditorHarness) -> Void)] = [
            ("paste", { $0.paste("Hi") }),
            ("pasted lines", { $0.paste("Hi\nyou") }),
            ("an address", { $0.paste("https://example.com/Hi") }),
            ("a key", { $0.key("Hi") }),
            ("dictation", { $0.view.insertText("Hi") }),
            ("a drop on the post", { $0.coordinator.drop("Hi", at: inside.location) }),
        ]
        let selections: [(String, NSRange)] = [
            ("caret in it", NSRange(location: inside.location, length: 0)),
            ("a word of it", inside),
            ("over its end", NSRange(location: inside.location, length: after.location + 3 - inside.location)),
            ("over its start", NSRange(location: 3, length: inside.location - 3)),
        ]
        for (place, selection) in selections {
            for (way, write) in words {
                let h = try editor(text)
                defer { h.tearDown() }
                h.select(selection)
                let before = h.view.selectedRange
                write(h)
                XCTAssertTrue(h.text.contains("Hi"), "\(way), \(place): the words are there: \(h.marked.debugDescription)")
                XCTAssertTrue(h.text.contains(post) || before.length > (post as NSString).length, "\(way), \(place): the post is whole: \(h.marked.debugDescription)")
                var steps = 0
                while h.view.undoManager?.canUndo == true, steps < 8 { h.undo(); steps += 1 }
                XCTAssertEqual(h.text, text, "\(way), \(place): taken back")
            }
            let h = try editor(text)
            defer { h.tearDown() }
            h.select(selection)
            h.cut()
            var steps = 0
            while h.view.undoManager?.canUndo == true, steps < 8 { h.undo(); steps += 1 }
            XCTAssertEqual(h.text, text, "cut, \(place): taken back")
        }
    }

    /// Two posts saved one after the other are two cards with page between
    /// them, as on the Mac, never one card touching the next.
    func testPostsInARowStandApart() throws {
        let post = byline + "  > Words of the post."
        for between in ["\n", "\n\n"] {
            let h = try editor("## Links\n" + post + between + post + "\n")
            defer { h.tearDown() }
            let all = fragments(h)
            let end = try XCTUnwrap(all.first { $0.card?.last == true })
            let next = try XCTUnwrap(all.last { $0.card?.first == true })
            let gap = next.layoutFragmentFrame.minY + next.card!.marginAbove - end.layoutFragmentFrame.minY - end.cardHeight(end.card!)
            XCTAssertEqual(gap, Tokens.space3, accuracy: 2, "between them: \(between.debugDescription)")
            // Each card keeps its padding inside, above the byline.
            let top = try XCTUnwrap(next.ownLines.first).typographicBounds.minY - next.card!.marginAbove
            XCTAssertEqual(top, Tokens.space4, accuracy: 1)
        }
    }

    /// Two posts in a row, the second named "Grace", on a page being read.
    private func twoPosts(after: String = "\nAfter them.\n") throws -> (h: EditorHarness, first: Int, second: Int) {
        let post = byline + "  > Words of the post."
        let other = post.replacingOccurrences(of: "Ada", with: "Grace")
        let h = try editor("A line above.\n\n" + post + "\n" + other + "\n" + after)
        _ = h.view.resignFirstResponder()
        EditorHarness.spin(0.3)
        let text = h.text as NSString
        return (h, text.range(of: "- ![|40](assets/face.png) **Ada").location, text.range(of: "- ![|40](assets/face.png) **Grace").location)
    }

    /// Each post's card as drawn, in the text view: its top and bottom edge.
    private func postEdges(_ h: EditorHarness) -> [(top: CGFloat, bottom: CGFloat)] {
        let inset = h.view.textContainerInset.top, all = fragments(h)
        return zip(all.filter { $0.card?.first == true }, all.filter { $0.card?.last == true }).map {
            ($0.layoutFragmentFrame.minY + $0.card!.marginAbove + inset, $1.layoutFragmentFrame.minY + $1.cardHeight($1.card!) + inset)
        }
    }

    /// The page between two posts belongs to them, half each: a touch there
    /// finds the nearer post, and no empty line or stray caret lives in it.
    func testTheRoomBetweenTwoPostsIsTheirs() throws {
        let (h, first, second) = try twoPosts()
        defer { h.tearDown() }
        let edges = postEdges(h)
        guard edges.count == 2 else { return XCTFail("two cards, got \(edges)") }
        let selector = try XCTUnwrap(h.coordinator.blockSelector)
        for (y, owner) in [(edges[0].bottom - 8, first), (edges[0].bottom + 2, first), (edges[0].bottom + 5, first),
                           (edges[1].top - 5, second), (edges[1].top - 2, second), (edges[1].top + 8, second)] {
            let point = CGPoint(x: h.view.bounds.midX, y: y)
            let at = h.view.offset(from: h.view.beginningOfDocument, to: try XCTUnwrap(h.view.closestPosition(to: point)))
            XCTAssertEqual(at < second ? first : second, owner, "a touch at \(y) in \(edges) lands at \(at), from \(String(describing: h.view.textLayoutManager?.textViewportLayoutController.viewportRange)), frames \(fragments(h).map(\.layoutFragmentFrame))")
            selector.select(0)
            selector.toggle(at: point)
            XCTAssertEqual(selector.starts, [0, owner], "and selects that post")
            selector.clear()
            EditorHarness.spin(0.5)
        }
    }

    // MARK: A closed block

    /// Two posts with the keyboard up, the caret at the end of the line above.
    private func typing() throws -> (h: EditorHarness, first: PostBlock.Post, second: PostBlock.Post) {
        let (h, first, second) = try twoPosts()
        _ = h.view.becomeFirstResponder()
        h.caret("A line above.".utf16.count)
        let text = h.text as NSString
        return (h, try XCTUnwrap(PostBlock.at(first, in: text)), try XCTUnwrap(PostBlock.at(second, in: text)))
    }

    /// The caret never stops in a post, nor does its Markdown ever show.
    func testTheCaretPassesOverPosts() throws {
        let (h, first, second) = try typing()
        defer { h.tearDown() }
        let after = (h.text as NSString).range(of: "\nAfter").location
        h.caret(first.range.location + 9)
        XCTAssertEqual(h.view.selectedRange, NSRange(location: after, length: 0), "down over both")
        h.caret(NSMaxRange(second.range))
        XCTAssertEqual(h.view.selectedRange, NSRange(location: first.range.location - 1, length: 0), "and up")
        for post in [first, second] {
            XCTAssertTrue(h.view.isHidden(NSRange(location: post.range.location, length: 2)))
        }
        XCTAssertEqual(fragments(h).filter { $0.byline != nil }.count, 2)
    }

    /// Backspace under a post selects it, again deletes it; Undo brings it back.
    func testBackspaceSelectsThenDeletes() throws {
        let (h, _, second) = try typing()
        defer { h.tearDown() }
        let before = h.text
        h.caret((before as NSString).range(of: "After").location)
        h.backspace()
        h.view.layoutIfNeeded()
        XCTAssertEqual(h.view.selectedRange, second.range)
        let ring = try XCTUnwrap(h.view.subviews.first { $0.accessibilityIdentifier == "selected-post" }, "the ring")
        let edges = postEdges(h)
        XCTAssertEqual(ring.frame.minY, edges[1].top - 2, accuracy: 1)
        XCTAssertEqual(ring.frame.maxY, edges[1].bottom + 2, accuracy: 1)
        h.backspace()
        XCTAssertFalse(h.text.contains("Grace"), h.text)
        XCTAssertTrue(h.text.contains("Ada"))
        h.view.layoutIfNeeded()
        XCTAssertNil(h.view.subviews.first { $0.accessibilityIdentifier == "selected-post" })
        h.undo()
        XCTAssertTrue(h.text.contains("Grace"), h.text)
    }

    /// Return and words typed on a selected post go on a line under it.
    func testTypingOnASelectedPostGoesUnderIt() throws {
        for keys in ["\nHi", "Hi"] {
            let (h, first, second) = try typing()
            defer { h.tearDown() }
            let one = (h.text as NSString).substring(with: first.range), two = (h.text as NSString).substring(with: second.range)
            h.select(first.range)
            h.type(keys)
            XCTAssertTrue(h.text.contains(one + "\n\nHi\n" + two), h.text)
        }
    }

    /// Edit text: the words alone, in the card, as one step of Undo.
    func testEditTextChangesOnlyTheWords() throws {
        let (h, first, _) = try typing()
        defer { h.tearDown() }
        let before = h.text
        h.coordinator.editWords(at: first.range.location)
        EditorHarness.spin(0.1)
        let field = try XCTUnwrap(h.view.subviews.first { $0.accessibilityIdentifier == "post-words" } as? UITextView)
        let edges = postEdges(h)
        XCTAssertEqual(field.text, "Words of the post.")
        XCTAssertTrue(field.frame.minY > edges[0].top && field.frame.maxY < edges[0].bottom, "\(field.frame) in \(edges[0])")
        field.text = "New words.\n\nAnd more."
        field.delegate?.textViewDidChange?(field)
        h.view.layoutIfNeeded()
        XCTAssertLessThan(field.frame.maxY, postEdges(h)[0].bottom, "the card grows with them")
        XCTAssertEqual(h.text, before, "nothing is written while they are open")
        h.view.postWords?.finish()
        XCTAssertNil(h.view.postWords)
        XCTAssertTrue(h.text.contains("**Ada**"))
        XCTAssertTrue(h.text.contains("  > New words.\n  >\n  > And more.\n"), h.text)
        XCTAssertFalse(h.view.subviews.contains { $0.accessibilityIdentifier == "post-words" })
        h.undo()
        XCTAssertEqual(h.text, before)
    }

    /// The post stays selected after Edit text, in its ring alone: no tint and
    /// no handles inside a closed card.
    func testNoHandlesInThePostAfterEditText() throws {
        let (h, start, _) = try twoPosts(after: "")
        defer { h.tearDown() }
        let first = try XCTUnwrap(PostBlock.at(start, in: h.text as NSString))
        h.view.becomeFirstResponder()
        h.select(first.range)
        h.coordinator.editWords(at: first.range.location)
        EditorHarness.spin(0.2)
        let field = try XCTUnwrap(h.view.subviews.first { $0.accessibilityIdentifier == "post-words" } as? UITextView)
        field.text += " Always."
        field.delegate?.textViewDidChange?(field)
        h.view.postWords?.finish()
        h.view.becomeFirstResponder()
        EditorHarness.spin(0.5)
        XCTAssertEqual(PostBlock.selected(h.view.selectedRange, in: h.text as NSString)?.range.location, first.range.location)
        let displays = GlyphInk.selectionDisplays(in: h.view)
        XCTAssertTrue(displays.contains(where: \.isActivated), "UIKit draws the selection")
        for display in displays {
            XCTAssertEqual(display.highlightView.isHidden ? [] : display.highlightView.selectionRects.map(\.rect).filter { $0.width > 0 }, [], "no tint")
            XCTAssertEqual(display.handleViews.filter { $0.window != nil && !$0.isHidden && $0.alpha > 0 }.map(\.frame), [], "no handles")
        }
    }

    /// A touch in the room between two posts, or on the page under the last
    /// block when it is one, asks for an empty line there.
    func testATouchBetweenPostsMakesRoom() throws {
        let (h, first, second) = try twoPosts(after: "")
        defer { h.tearDown() }
        let edges = postEdges(h), x = h.view.bounds.midX
        let one = try XCTUnwrap(PostBlock.at(first, in: h.text as NSString)), two = try XCTUnwrap(PostBlock.at(second, in: h.text as NSString))
        XCTAssertEqual(h.coordinator.postToWriteUnder(at: CGPoint(x: x, y: (edges[0].bottom + edges[1].top) / 2), in: h.view), one)
        XCTAssertEqual(h.coordinator.postToWriteUnder(at: CGPoint(x: x, y: edges[1].bottom + 40), in: h.view), two)
        XCTAssertNil(h.coordinator.postToWriteUnder(at: CGPoint(x: x, y: (edges[1].top + edges[1].bottom) / 2), in: h.view))
        h.coordinator.writeUnder(one, in: h.view)
        h.type("Hi")
        let text = h.text as NSString
        XCTAssertEqual(text.range(of: "Hi").location, NSMaxRange(one.range) + 2)
    }

    /// Words written on the page under a post, then deleted: Backspace gets
    /// back to the post and the note is as it was, its empty lines and its
    /// last newline too.
    func testWordsUnderAPostDeletedLeaveTheNoteAsItWas() throws {
        let post = byline + "  > Words of the post."
        for after in ["", "\n", "\n\n- [ ] Call the harbour\n", "\n- [ ] Call the harbour\n", "\n\n\nWords.\n"] {
            let h = try editor("A line above.\n\n" + post + after)
            defer { h.tearDown() }
            let before = h.text, at = (before as NSString).range(of: "- ![|40]").location
            let one = try XCTUnwrap(PostBlock.at(at, in: before as NSString))
            for keys in ["", "Hi there"] {
                h.coordinator.writeUnder(one, in: h.view)
                h.type(keys)
                h.backspace(keys.count + 1)
                XCTAssertEqual(h.text, before, "\(keys.debugDescription) typed, before \(after.debugDescription)")
                XCTAssertEqual(h.view.selectedRange, one.range, "the post is selected, before \(after.debugDescription)")
            }
            // Typed on the selected post, the words go under it: the same.
            h.type("Hi")
            h.backspace(3)
            XCTAssertEqual(h.text, before, "typed on the post, before \(after.debugDescription)")
        }
    }

    /// X's logo, top right on the card, opens the post it is on: also with
    /// another post right above it, and 44 points wide to the finger.
    func testTheLogoOpensItsPost() throws {
        let (h, first, second) = try twoPosts()
        defer { h.tearDown() }
        let edges = postEdges(h), text = h.text as NSString
        let right = h.view.textContainerInset.left + h.view.textContainer.size.width - h.view.textContainer.lineFragmentPadding
        for (start, edge) in zip([first, second], edges) {
            let post = try XCTUnwrap(PostBlock.at(start, in: text))
            // 32 across, 16 from the card's edge, in the middle of a byline 48 tall.
            let center = CGPoint(x: right - 32, y: edge.top + 40)
            let logo = try XCTUnwrap(h.coordinator.postLogo(at: center, in: h.view), "a logo at \(center)")
            XCTAssertEqual(logo.midX, center.x, accuracy: 1)
            XCTAssertEqual(logo.midY, center.y, accuracy: 1)
            // Its corners too are the post's, not the room between the two.
            for corner in [CGPoint(x: center.x - 21, y: center.y - 21), CGPoint(x: center.x + 21, y: center.y + 21)] {
                XCTAssertNotNil(h.coordinator.postLogo(at: corner, in: h.view))
                XCTAssertEqual(h.coordinator.post(at: corner, in: h.view), post)
                XCTAssertNil(h.coordinator.postToWriteUnder(at: corner, in: h.view))
            }
            XCTAssertNil(h.coordinator.postLogo(at: CGPoint(x: center.x - 26, y: center.y), in: h.view))
            XCTAssertNil(h.coordinator.postLogo(at: CGPoint(x: center.x, y: edge.bottom - 8), in: h.view), "the words are the card's")
        }
        XCTAssertEqual(h.view.accessibilityCustomActions?.map(\.name), ["Open Ada's post on X", "Open Grace's post on X"])
    }

    /// While its words are open Done stands there, and the logo is away.
    func testDoneTakesTheLogosPlace() throws {
        let (h, first, _) = try twoPosts()
        defer { h.tearDown() }
        h.coordinator.editWords(at: first)
        EditorHarness.spin(0.1)
        let done = try XCTUnwrap(h.view.subviews.first { $0.accessibilityIdentifier == "post-words-done" })
        XCTAssertNil(h.coordinator.postLogo(at: CGPoint(x: done.frame.midX, y: done.frame.midY), in: h.view))
        h.view.postWords?.finish()
        XCTAssertNotNil(h.coordinator.postLogo(at: CGPoint(x: done.frame.maxX - 16, y: done.frame.midY), in: h.view))
    }

    /// The menu of a post holds only what a closed block can do.
    func testAPostsMenu() throws {
        let (h, first, _) = try twoPosts()
        defer { h.tearDown() }
        let selector = try XCTUnwrap(h.coordinator.blockSelector)
        selector.select(first)
        let state = BlockSelectionModel.shared.state
        XCTAssertEqual(BlockVerb.bar(state) + BlockVerb.more(state), [.move, .askAI, .zoom, .duplicate, .copy, .copyText, .editText])
        selector.copyWords()
        XCTAssertEqual(h.pasteboard, "Words of the post.")
        selector.clear()
    }

    /// A selected post is held whole: its highlight runs one inset
    /// outside the card, never through its padding, and two keep a seam.
    func testASelectedPostIsHeldWhole() throws {
        let (h, first, second) = try twoPosts()
        defer { h.tearDown() }
        let selector = try XCTUnwrap(h.coordinator.blockSelector)
        selector.select(first)
        selector.select(second)
        EditorHarness.spin(0.6)
        let edges = postEdges(h)
        let shown = h.view.subviews.filter { $0.accessibilityIdentifier == "selected-block" }.map(\.frame).sorted { $0.minY < $1.minY }
        guard shown.count == 2, edges.count == 2 else { return XCTFail("two posts, got \(shown), \(edges)") }
        XCTAssertEqual(shown[0].minY, edges[0].top - Tokens.space2, accuracy: 1)
        XCTAssertEqual(shown[1].maxY, edges[1].bottom + Tokens.space2, accuracy: 1)
        for (frame, edge) in zip(shown, edges) {
            XCTAssertTrue(frame.minY < edge.top && frame.maxY > edge.bottom, "\(frame) around \(edge)")
        }
        XCTAssertEqual(shown[1].minY - shown[0].maxY, Tokens.space1, accuracy: 1, "a seam between them")
    }

    /// A post dragged over its neighbour lands whole, and they still stand apart.
    func testAPostDraggedPastAnotherLandsWhole() throws {
        let (h, first, second) = try twoPosts()
        defer { h.tearDown() }
        let text = h.text as NSString, after = text.range(of: "\nAfter").location
        let one = text.substring(with: NSRange(location: first, length: second - first))
        let two = text.substring(with: NSRange(location: second, length: after - second))
        let edges = postEdges(h)
        let blocks = try XCTUnwrap(h.coordinator.blockDrag)
        let from = CGPoint(x: 8, y: edges[0].top + 20), to = CGPoint(x: 8, y: from.y + edges[1].top - edges[0].top - 6)
        XCTAssertTrue(blocks.begin(at: from))
        for i in 1...8 {
            blocks.track(.changed, at: CGPoint(x: 8, y: from.y + (to.y - from.y) * CGFloat(i) / 8))
            EditorHarness.spin(0.02)
        }
        blocks.track(.ended, at: to)
        EditorHarness.spin(0.9)
        XCTAssertEqual(h.text, "A line above.\n\n" + two + one + "\nAfter them.\n")
        let now = postEdges(h)
        guard now.count == 2 else { return XCTFail("two cards, got \(now)") }
        XCTAssertEqual(now[1].top - now[0].bottom, Tokens.space3, accuracy: 2)
    }

    /// Held at the page's end, a drag scrolls on: the posts that come on
    /// screen make room whole, so nothing lands inside one.
    func testADragThatScrollsNeverLandsInsideAPost() throws {
        let posts = (1...14).map { byline.replacingOccurrences(of: "Ada", with: "Ada \($0)") + "  > One.\n  >\n  > Two.\n  >\n  > Three.\n" }
        let h = try editor("Carried.\n" + posts.joined() + "\nThe end.\n")
        defer { h.tearDown() }
        _ = h.view.resignFirstResponder()
        EditorHarness.spin(0.3)
        let blocks = try XCTUnwrap(h.coordinator.blockDrag)
        let line = h.view.caretRect(for: h.view.beginningOfDocument)
        let from = CGPoint(x: 8, y: line.midY)
        XCTAssertTrue(blocks.begin(at: from))
        let low = h.view.contentOffset.y + h.view.bounds.height - h.view.adjustedContentInset.bottom - 30
        for i in 1...8 {
            blocks.track(.changed, at: CGPoint(x: 8, y: from.y + (low - from.y) * CGFloat(i) / 8))
            EditorHarness.spin(0.02)
        }
        let start = h.view.contentOffset.y
        EditorHarness.spin(1.5)
        XCTAssertGreaterThan(h.view.contentOffset.y, start + 100, "the page scrolled under the finger")
        blocks.track(.ended, at: CGPoint(x: 8, y: h.view.contentOffset.y + low - start))
        EditorHarness.spin(0.9)
        XCTAssertFalse(h.text.hasPrefix("Carried."), "the line moved")
        for post in posts { XCTAssertTrue(h.text.contains(post), "a post was split: \(h.text.debugDescription)") }
    }

    /// A portrait photo reaches both sides of its card: as much card on its
    /// right as on its left.
    func testAPortraitPhotoFillsItsCard() throws {
        let h = try editor(byline + "  > ![](assets/tall.png)\n")
        defer { h.tearDown() }
        let photo = try XCTUnwrap(fragments(h).flatMap(\.imageFrames).first { !$0.round }?.rect)
        let column = h.view.textContainer.size.width - 2 * h.view.textContainer.lineFragmentPadding
        XCTAssertEqual(photo.width, column - 2 * Tokens.space4, accuracy: 1)
        XCTAssertEqual(photo.height, photo.width * 1.37, accuracy: 2)
        // Selecting blocks narrows the text and the card: the photo stays inside it.
        let selector = try XCTUnwrap(h.coordinator.blockSelector)
        selector.select(0)
        EditorHarness.spin(0.6)
        let narrowed = try XCTUnwrap(fragments(h).flatMap(\.imageFrames).first { !$0.round }?.rect)
        XCTAssertEqual(narrowed.width, column - BlockSelector.ringGutter - 2 * Tokens.space4, accuracy: 1)
    }

    /// A post kept under a parent bullet (Mario, 2026-12-19) is the same card,
    /// from that item's words on; what is around it stays a list.
    func testAPostUnderABulletIsACard() throws {
        for indent in ["  ", "    ", "\t"] {
            let card = (byline + "  > Words of the post.\n  >\n  > ![](assets/page.png)").components(separatedBy: "\n").map { $0.isEmpty ? "" : indent + $0 }.joined(separator: "\n")
            let h = try editor("- Should I?\n\(card)\n- After\n-\n\nEnd\n")
            defer { h.tearDown() }
            let parts = fragments(h).compactMap(\.card)
            XCTAssertEqual(parts.filter(\.first).count, 1, "one card, indent \(indent.debugDescription)")
            XCTAssertEqual(parts.filter(\.last).count, 1)
            XCTAssertTrue(parts.allSatisfy { $0.inset > 0 && $0.inset == parts[0].inset })
            XCTAssertNotNil(fragments(h).first { $0.card?.first == true }?.byline, "the byline drawn as X does")
            XCTAssertEqual(fragments(h).filter { $0.card != nil }.flatMap(\.imageFrames).count, 1)
            XCTAssertEqual(fragments(h).filter { $0.marker?.kind == .bullet }.count, 3, "its parent, the item after and the empty one")
            XCTAssertTrue(h.view.isHidden(NSRange(location: (h.text as NSString).range(of: "-\n\nEnd").location, length: 1)), "an empty item is its dot, no dash")
        }
    }

    /// The shape Mario's daily note of 2026-12-17 holds, line by line.
    func testThePostInTheDailyNoteOf17December() throws {
        let post = "https://x.com/austin_rief/status/2001"
        let h = try editor("""
        - Should I become a B2B Influencer?

          - ![|40](assets/face.png) **Austin Rief \u{2615}\u{FE0F}** [@austin_rief](https://x.com/austin_rief) [17 Dec 2026](\(post)) [[X posts]]\u{20}

            > Should I become one?
            >
            > The second paragraph.

        -


        """)
        defer { h.tearDown() }
        let all = fragments(h), parts = all.compactMap(\.card)
        XCTAssertEqual(parts.filter(\.first).count, 1)
        XCTAssertEqual(parts.filter(\.last).count, 1)
        XCTAssertFalse(parts.contains { $0.inset == 0 }, "one card under its parent")
        XCTAssertNotNil(all.first { $0.card?.first == true }?.byline)
        XCTAssertEqual(all.filter { $0.marker?.kind == .bullet }.count, 2, "its parent and the empty item")
        XCTAssertTrue(h.view.isHidden(NSRange(location: (h.text as NSString).range(of: "\n-\n").location + 1, length: 1)), "no dash shows")
    }

    /// A dash under a line of words underlines it in Markdown, and a post's
    /// item that only holds another quoted item is no card itself.
    func testWhatIsNoCardNorBullet() throws {
        let h = try editor("Words\n-\n\n" + byline + "  - child\n    > its quote\n- [ ] Reply to [Ada](https://x.com/ada/status/2)\n    > her words\n")
        defer { h.tearDown() }
        XCTAssertFalse(fragments(h).contains { $0.card != nil })
        XCTAssertEqual(fragments(h).filter { $0.marker != nil }.count, 3, "the byline, its child and the task: the dash is none")
    }

    /// Indented, a saved post goes under the item above whole, and stays a card.
    func testAPostIndentsWhole() throws {
        let h = try editor("- Should I?\n" + byline + "  > Words.\n  >\n  > More.\n")
        defer { h.tearDown() }
        h.select(try XCTUnwrap(PostBlock.at(14, in: h.text as NSString)).range)
        h.command(.indent)
        XCTAssertEqual(h.text, "- Should I?\n  " + byline + "    > Words.\n    >\n    > More.\n")
        XCTAssertNotNil(EditorSyntax.xCard(h.text as NSString, NSRange(location: 14, length: 0)))
    }

    /// The link alone goes in at once; the post's card is read after.
    func testALinkPastedInAnEmptyBulletTakesItsPlace() throws {
        let url = "https://x.com/ada/status/2001", head = try XCTUnwrap(XPostCard.head(url))
        for (note, expected) in [("- Should I?\n  - |\n- After", "- Should I?\n  \(head)\n- After"), ("- Should I?\n  - \n|", "- Should I?\n  - \n\(head)"), ("- |", head), ("|", head),
                                 ("- Read |", "- Read \(url)")] {
            let h = EditorHarness(note)
            defer { h.tearDown() }
            h.paste(url)
            XCTAssertEqual(h.text, expected, note)
        }
    }

    /// Sync writes a note before its photos: the open page draws them as they land.
    func testPhotosThatLandAfterTheirNoteDraw() throws {
        let photos = (1...8).map { "x-2133555315786576171-\($0).png" }
        let h = try editor(byline + "  > Words.\n  >\n" + photos.map { "  > ![](assets/\($0))" }.joined(separator: "\n  >\n") + "\n")
        defer { h.tearDown() }
        XCTAssertEqual(fragments(h).filter { $0.card != nil }.flatMap(\.imageFrames).count, 0, "none is here yet")
        let assets = h.root.appendingPathComponent("assets")
        for photo in photos { try FileManager.default.copyItem(at: assets.appendingPathComponent("page.png"), to: assets.appendingPathComponent(photo)) }
        Vault.filesChanged(photos.map { "assets/" + $0 })
        EditorHarness.spin(0.2)
        h.view.fill?.styleAll()
        h.view.textLayoutManager!.ensureLayout(for: h.view.textLayoutManager!.documentRange)
        XCTAssertEqual(fragments(h).filter { $0.card != nil }.flatMap(\.imageFrames).count, 8)
        XCTAssertTrue(h.view.isHidden((h.text as NSString).range(of: "![](assets/x-2133555315786576171-8.png)")), "and no Markdown shows")
    }

    func testHeadingsInALongPost() throws {
        let part = ["  > Words right above.", "  > ### Phase (Grounded Audit)", "  > More words.", "  > #### Shape the Codebase", "  > - one", "  >"]
        let text = byline + Array(repeating: part, count: 150).joined().joined(separator: "\n") + "\n"
        let h = try editor(text)
        let ns = text as NSString, storage = h.view.textStorage
        var found = NSRange(location: 0, length: 0), headings = 0
        while true {
            found = ns.range(of: "###", range: NSRange(location: NSMaxRange(found), length: ns.length - NSMaxRange(found)))
            guard found.location != NSNotFound else { break }
            let line = ns.lineRange(for: found)
            let words = NSMaxRange(line) - 3
            XCTAssertTrue(h.view.isHidden(found), "the marker at \(found.location)")
            let font = try XCTUnwrap(storage.attribute(.font, at: words, effectiveRange: nil) as? UIFont)
            XCTAssertTrue(MarkdownStyler.isHeavy(font), "a heading's face at \(words)")
            XCTAssertNotNil(storage.attribute(.koreCard, at: words, effectiveRange: nil), "in the post's card at \(words)")
            headings += 1
            found = line
        }
        XCTAssertEqual(headings, 300)
        h.tearDown()
    }

    func testHeadingsInAQuoteAndACallout() throws {
        for text in ["> Words\n> ### Inside\n> more\n", "> [!note] Title\n> ### Inside\n> more\n"] {
            let h = try editor(text)
            let at = (text as NSString).range(of: "###").location
            XCTAssertTrue(h.view.isHidden(NSRange(location: at, length: 3)), text)
            XCTAssertTrue(MarkdownStyler.isHeavy(h.view.textStorage.attribute(.font, at: at + 5, effectiveRange: nil) as! UIFont), text)
            h.tearDown()
        }
    }
}
