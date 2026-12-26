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

    /// A portrait photo reaches both sides of its card: as much card on its
    /// right as on its left.
    func testAPortraitPhotoFillsItsCard() throws {
        let h = try editor(byline + "  > ![](assets/tall.png)\n")
        defer { h.tearDown() }
        let photo = try XCTUnwrap(fragments(h).flatMap(\.imageFrames).first { !$0.round }?.rect)
        let column = h.view.textContainer.size.width - 2 * h.view.textContainer.lineFragmentPadding
        XCTAssertEqual(photo.width, column - 2 * Tokens.space4, accuracy: 1)
        XCTAssertEqual(photo.height, photo.width * 1.37, accuracy: 2)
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
            XCTAssertFalse(parts.contains(where: \.rule), "its words are no plain quote")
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
        XCTAssertFalse(parts.contains { $0.rule || $0.inset == 0 }, "one card under its parent, no plain quote")
        XCTAssertNotNil(all.first { $0.card?.first == true }?.byline)
        XCTAssertEqual(all.filter { $0.marker?.kind == .bullet }.count, 2, "its parent and the empty item")
        XCTAssertTrue(h.view.isHidden(NSRange(location: (h.text as NSString).range(of: "\n-\n").location + 1, length: 1)), "no dash shows")
    }

    /// A dash under a line of words underlines it in Markdown, and a post's
    /// item that only holds another quoted item is no card itself.
    func testWhatIsNoCardNorBullet() throws {
        let h = try editor("Words\n-\n\n" + byline + "  - child\n    > its quote\n- [ ] Reply to [Ada](https://x.com/ada/status/2)\n    > her words\n")
        defer { h.tearDown() }
        XCTAssertFalse(fragments(h).contains { $0.card != nil && $0.card?.rule != true })
        XCTAssertEqual(fragments(h).filter { $0.marker != nil }.count, 3, "the byline, its child and the task: the dash is none")
    }

    /// Indented, a saved post goes under the item above whole, and stays a card.
    func testAPostIndentsWhole() throws {
        let h = try editor("- Should I?\n" + byline + "  > Words.\n  >\n  > More.\n")
        defer { h.tearDown() }
        h.view.selectedRange = NSRange(location: 14, length: 0)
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
