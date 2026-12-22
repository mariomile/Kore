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
        XCTAssertEqual(LinkLooks.moment("https://www.youtube.com/watch?v=aircAruvnKk&t=1m30s")?.seconds, 90)
        XCTAssertEqual(LinkLooks.moment("https://youtu.be/aircAruvnKk?t=1h2m3s")?.seconds, 3723)
        XCTAssertNil(LinkLooks.moment("https://youtu.be/aircAruvnKk?t=soon"))
        XCTAssertEqual(LinkLooks.moments(in: "[7:05](https://youtu.be/abc?t=425) A plain line", id: "abc").map(\.seconds), [425])
        XCTAssertNil(LinkLooks.moment("https://youtu.be/aircAruvnKk?t=9000000000000000h"), "no time, and no crash")
        let link = { (second: Int) in "[0:0\(second)](https://youtu.be/abc?t=\(second)) x" }
        let shapes = "1. \(link(1))\n- [ ] \(link(2))\n> - \(link(3))\n\n```\n\(link(4))\n```\n\(link(5))\nSee \(link(6))"
        XCTAssertEqual(LinkLooks.moments(in: shapes, id: "abc").map(\.seconds), [1, 2, 3, 5], "any line of its own, never code")
        XCTAssertEqual(LinkLooks.preview("![A talk](https://youtu.be/aircAruvnKk)")?.url, "https://youtu.be/aircAruvnKk")
    }

    /// Words that are the address itself read plain, never a pill (links-storage.md).
    func testALinkNamedByItsAddressReadsPlain() {
        XCTAssertEqual(spot("See [https://kore.app](https://kore.app) now.", at: "kore")?.look, .plain)
        XCTAssertEqual(spot("See [kore.app/](https://www.kore.app) now.", at: "kore")?.look, .plain)
        XCTAssertEqual(spot("See [Kore](https://kore.app) now.", at: "Kore")?.look, .mention)
        XCTAssertTrue(LinkLooks.namesItself("HTTPS://Kore.app/", "https://kore.app"))
        XCTAssertFalse(LinkLooks.namesItself("Kore", "https://kore.app"))
    }

    /// A saved moment is a mention with YouTube's mark.
    func testAMomentIsAMentionWithYouTubesMark() {
        let line = "- [7:05](https://youtu.be/aircAruvnKk?t=425) The chain rule"
        XCTAssertEqual(spot(line, at: "7:05")?.look, .mention)
        XCTAssertEqual(LinkLooks.favicon(for: "https://youtu.be/aircAruvnKk?t=425"), "https://www.youtube.com/favicon.ico")
    }

    /// A pill whose page was never read shows the site's own icon, not a
    /// letter: x.com's is the X logo (Mario 2026-12-20).
    func testAPillFallsBackToTheSitesOwnIcon() {
        XCTAssertEqual(LinkLooks.favicon(for: "https://x.com/brian_armstrong"), "https://x.com/favicon.ico")
    }

    /// A moment goes under its video, after the moments saved before it;
    /// a video inside a list gets its moments after that whole list.
    func testWhereANewMomentGoes() {
        func insert(_ text: String, _ previewLine: String) -> String {
            let ns = text as NSString
            let line = ns.lineRange(for: ns.range(of: previewLine))
            let (at, prefix) = LinkLooks.momentInsertion(in: ns, after: line, id: "aircAruvnKk")
            return ns.replacingCharacters(in: NSRange(location: at, length: 0), with: prefix + "- NEW")
        }
        let video = "![](https://www.youtube.com/watch?v=aircAruvnKk)"
        XCTAssertEqual(insert("\(video)\n\nAfter.\n", video), "\(video)\n- NEW\n\nAfter.\n")
        let saved = "\(video)\n- [0:10](https://youtu.be/aircAruvnKk?t=10) one\n\nAfter.\n"
        XCTAssertEqual(insert(saved, video), "\(video)\n- [0:10](https://youtu.be/aircAruvnKk?t=10) one\n- NEW\n\nAfter.\n")
        let listed = "- Watch:\n- \(video)\n- Then notes\n  more\nAfter.\n"
        XCTAssertEqual(insert(listed, "- " + video), "- Watch:\n- \(video)\n- Then notes\n  more\n\n- NEW\nAfter.\n")
        let listedSaved = "- \(video)\n- Then notes\n\n- [0:10](https://youtu.be/aircAruvnKk?t=10) one\n"
        XCTAssertEqual(insert(listedSaved, "- " + video), "- \(video)\n- Then notes\n\n- [0:10](https://youtu.be/aircAruvnKk?t=10) one\n- NEW\n")
    }
}
