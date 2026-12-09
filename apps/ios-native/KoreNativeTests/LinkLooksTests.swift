import XCTest
@testable import Kore_Native

/// How a link reads (mention, card, preview, plain) is the Markdown itself
/// (bench/links-storage.md): these pin that contract.
final class LinkLooksTests: XCTestCase {
    private func spot(_ text: String, at needle: String) -> LinkSpot? {
        let ns = text as NSString
        return LinkLooks.spot(in: ns, at: ns.range(of: needle).location)
    }

    func testEachLookIsFoundInTheMarkdown() {
        XCTAssertEqual(spot("See [Stripe pricing](https://stripe.com/pricing) here.", at: "Stripe")?.look, .mention)
        XCTAssertEqual(spot("See [Stripe pricing](https://stripe.com/pricing) here.", at: "Stripe")?.title, "Stripe pricing")
        XCTAssertEqual(spot("https://en.wikipedia.org/wiki/Speech", at: "wikipedia")?.look, .card)
        XCTAssertEqual(spot("![](https://www.youtube.com/watch?v=aircAruvnKk)", at: "youtube")?.look, .preview)
        XCTAssertEqual(spot("The report <https://example.com/report> stays.", at: "example")?.look, .plain)
        XCTAssertNil(spot("No link on this line.", at: "link"))
    }

    func testCardAndPreviewNeedTheirOwnLine() {
        let inline = spot("See [Stripe](https://stripe.com) here.", at: "Stripe")!
        XCTAssertFalse(inline.ownLine)
        XCTAssertFalse(LinkLooks.allows(.card, for: inline))
        XCTAssertFalse(LinkLooks.allows(.preview, for: inline))
        XCTAssertTrue(LinkLooks.allows(.plain, for: inline))
        let alone = spot("[Stripe](https://stripe.com)", at: "Stripe")!
        XCTAssertTrue(LinkLooks.allows(.card, for: alone))
    }

    func testSwitchingWritesTheLookAsMarkdown() {
        let s = spot("https://www.youtube.com/watch?v=aircAruvnKk", at: "youtube")!
        XCTAssertEqual(LinkLooks.markdown(s, as: .preview, title: nil), "![](https://www.youtube.com/watch?v=aircAruvnKk)")
        XCTAssertEqual(LinkLooks.markdown(s, as: .plain, title: nil), "<https://www.youtube.com/watch?v=aircAruvnKk>")
        XCTAssertEqual(LinkLooks.markdown(s, as: .mention, title: "Neural networks"), "[Neural networks](https://www.youtube.com/watch?v=aircAruvnKk)")
        let page = spot("https://stripe.com/pricing", at: "stripe")!
        XCTAssertEqual(LinkLooks.markdown(page, as: .mention, title: nil), "[stripe.com](https://stripe.com/pricing)")
        XCTAssertEqual(LinkLooks.markdown(page, as: .preview, title: nil), "```embed\nhttps://stripe.com/pricing\nlayout: large\n```")
    }

    func testDefaultLookBySite() {
        let defaults = UserDefaults(suiteName: "LinkLooksTests")!
        defaults.removePersistentDomain(forName: "LinkLooksTests")
        XCTAssertEqual(LinkLooks.defaultLook(for: "https://youtu.be/aircAruvnKk", defaults: defaults), .preview)
        XCTAssertEqual(LinkLooks.defaultLook(for: "https://x.com/jack/status/20", defaults: defaults), .preview)
        XCTAssertEqual(LinkLooks.defaultLook(for: "https://stripe.com", defaults: defaults), .card)
        defaults.set(LinkLook.mention.rawValue, forKey: "links.other")
        XCTAssertEqual(LinkLooks.defaultLook(for: "https://stripe.com", defaults: defaults), .mention)
    }

    func testSavedMoments() {
        XCTAssertEqual(LinkLooks.momentLine(id: "abc", seconds: 425), "- [7:05](https://youtu.be/abc?t=425) ")
        XCTAssertEqual(LinkLooks.clock(3723), "1:02:03")
        let text = "![](https://youtu.be/abc)\n\n- [0:00](https://youtu.be/abc?t=0) Intro\n- [7:05](https://youtu.be/abc?t=425) Latency\n- [1:00](https://youtu.be/other?t=60) Not this one\n"
        let found = LinkLooks.moments(in: text, id: "abc")
        XCTAssertEqual(found.map(\.seconds), [0, 425])
        XCTAssertEqual(found.map(\.label), ["Intro", "Latency"])
        XCTAssertEqual(LinkLooks.moment("https://youtu.be/aircAruvnKk?t=425")?.seconds, 425)
    }
}
