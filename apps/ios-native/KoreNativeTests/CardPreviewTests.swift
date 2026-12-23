import XCTest
@testable import Kore_Native

final class CardPreviewTests: XCTestCase {
    func testDropsFrontmatterTitleAndTagLines() {
        let p = CardPreview.make("---\ntags: [x]\n---\n# Title\n#inbox\n\nTest\n\n- Pick up keys\n- [ ] Send deposit\n- [x] Book viewing\n\n#done\n")
        XCTAssertEqual(p.blocks, [.paragraph("Test"), .bullet("Pick up keys"), .task("Send deposit", done: false), .task("Book viewing", done: true)])
        XCTAssertNil(p.picture)
    }

    func testXPostIsAPostNotRawSyntax() {
        let p = CardPreview.make("- ![|40](x-avatar-ada.jpg) **Ada Labs** [@adalabs](https://x.com/adalabs) [8 Dec 2026](https://x.com/adalabs/status/1) [[X posts]]\n\n  > Small tools beat big plans.\n  >\n  > ![](x-1-1.jpg)\n")
        XCTAssertEqual(p.blocks, [.post(name: "Ada Labs", handle: "adalabs", date: "8 Dec 2026", avatar: "x-avatar-ada.jpg", words: ["Small tools beat big plans."])])
        // The avatar never becomes the card's picture; the post's photo does.
        XCTAssertEqual(p.picture, "x-1-1.jpg")
    }

    func testASharedXPostIsAPostNotItsSnapshot() {
        let p = CardPreview.make("![](https://x.com/ada/status/1)<!-- {\"snapshot\":{\"kind\":\"x-post\",\"data\":{\"id\":\"1\",\"author\":{\"name\":\"Ada\",\"handle\":\"ada\"},\"body\":[{\"type\":\"text\",\"text\":\"Small tools.\"}]}}} -->\n")
        XCTAssertEqual(p.blocks, [.post(name: "Ada", handle: "ada", date: "", avatar: nil, words: ["Small tools."])])
    }

    func testTablesLinksAndPicture() {
        let p = CardPreview.make("![](view.png)\n\n| Flat | Rent |\n|---|---|\n| A | 1200 |\n\n- https://lnkd.in/abc\n\nhttps://example.com\n")
        XCTAssertEqual(p.picture, "view.png")
        XCTAssertEqual(p.blocks, [.table([["Flat", "Rent"], ["A", "1200"]]), .link("https://lnkd.in/abc"), .link("https://example.com")])
    }

    func testNoiseIsDropped() {
        let p = CardPreview.make("```\ncode\n```\n%% hidden %%\n<!-- c -->\n---\n[ref]: https://x.y\n> [!note] Callout words\nReal words.\n")
        XCTAssertEqual(p.blocks, [.quote("Callout words"), .paragraph("Real words.")])
    }

    func testEmptyNoteHasNoBlocks() {
        XCTAssertTrue(CardPreview.make("# Empty idea\n").blocks.isEmpty)
        XCTAssertTrue(CardPreview.make("---\nprivate: true\n---\nhttps://example.com\n").isPrivate)
        XCTAssertFalse(CardPreview.make("https://example.com\n").isPrivate)
    }

    func testCutsAtABlockBoundaryPastTheBudget() {
        let para = String(repeating: "word ", count: 30)
        let p = CardPreview.make((0..<10).map { _ in para }.joined(separator: "\n\n"))
        XCTAssertLessThan(p.blocks.count, 10)
        XCTAssertGreaterThanOrEqual(p.blocks.count, 3)
    }

    func testInitialsAndLinkedInTitles() {
        XCTAssertEqual(Initials.of("Ada Lovelace"), "AL")
        XCTAssertEqual(Initials.of("tomola_group"), "TG")
        XCTAssertEqual(LinkPreviews.cleanLinkedInTitle("Ship small | Ada Labs posted on the topic | LinkedIn"), "Ship small")
        XCTAssertTrue(LinkIDs.isLinkedIn(URL(string: "https://lnkd.in/abc")!))
        XCTAssertEqual(LinkPreviews.linkedInEmbed(URL(string: "https://www.linkedin.com/feed/update/urn:li:activity:123/")!)?.absoluteString, "https://www.linkedin.com/embed/feed/update/urn:li:activity:123")
    }

    /// lnkd.in's "you are leaving LinkedIn" page names where the link goes.
    func testShortLinkTargetIsReadFromTheLeavingPage() {
        let page = #"<a class="btn" data-tracking-control-name="external_url_click" data-tracking-will-navigate href="https://www.youtube.com/watch?v=PjfX4CjSVGE&amp;t=5">Continue</a>"#
        XCTAssertEqual(LinkPreviews.shortLinkTarget(in: page)?.absoluteString, "https://www.youtube.com/watch?v=PjfX4CjSVGE&t=5")
        XCTAssertNil(LinkPreviews.shortLinkTarget(in: #"<a data-tracking-control-name="external_url_click" href="https://lnkd.in/x">"#))
        XCTAssertNil(LinkPreviews.shortLinkTarget(in: "<title>LinkedIn</title>"))
    }
}
