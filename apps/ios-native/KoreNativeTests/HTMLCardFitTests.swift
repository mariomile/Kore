import UIKit
import WebKit
import XCTest
@testable import Kore_Native

/// A shown HTML embed is as tall as what it draws.
@MainActor
final class HTMLCardFitTests: XCTestCase {
    /// Measured in both rooms, the way a card opens.
    private func opened(_ first: CGFloat, _ second: CGFloat) -> (fit: HTMLCardFit, height: CGFloat?) {
        var fit = HTMLCardFit()
        XCTAssertNil(fit.height(content: first, frame: 384, share: 0, cap: 580), "one room says nothing")
        let height = fit.height(content: second, frame: 584, share: (second - first) / 200, cap: 580)
        return (fit, height)
    }

    func testTheCardFollowsItsContentUpToTheCap() {
        var (fit, height) = opened(176, 176)
        XCTAssertEqual(height, 176, "short")
        XCTAssertEqual(fit.height(content: 551, frame: 176, share: 0, cap: 580), 551, "a part opens")
        XCTAssertEqual(fit.height(content: 176, frame: 551, share: 0, cap: 580), 176, "and closes")
        // Lines that keep coming are never taken for a frame's own size.
        for lines in 1...20 { height = fit.height(content: 176 + CGFloat(lines) * 20, frame: 156 + CGFloat(lines) * 20, share: 0.05, cap: 580) }
        XCTAssertEqual(height, 576, "it still follows")
        XCTAssertEqual(fit.height(content: 1190, frame: 576, share: 0, cap: 580), 580, "the rest scrolls inside")
    }

    /// Markup that starts to follow its frame once open can't shrink the card for good.
    func testContentThatTurnsFrameSizedStopsTheCard() {
        var (fit, height) = opened(176, 176)
        for _ in 0..<12 {
            let frame = height ?? 0
            height = fit.height(content: frame / 2, frame: frame, share: 0.5, cap: 580)
        }
        XCTAssertEqual(height, 384)
    }

    func testContentSizedByItsFrameOpensAtTheStandardHeight() {
        XCTAssertEqual(opened(384, 584).height, 384, "as tall as its room")
        XCTAssertEqual(opened(192, 292).height, 384, "half of it")
        XCTAssertEqual(opened(414, 614).height, 384, "under a heading")
        XCTAssertEqual(opened(0, 0).height, 384, "out of the page's flow")
    }

    /// The real page in the real note: a short one, a part that opens past the
    /// cap, then one that closes above what is being read.
    func testAShownEmbedIsAsTallAsItsPage() throws {
        let html = "<style>p{margin:0;height:100px}</style><p>one</p><p style=\"margin-top:20px\">two</p>"
        let harness = EditorHarness(raw: "intro\n\n```embed\n\(html)\n```\n\n" + (1...60).map { "Line \($0)\n\n" }.joined(), selection: NSRange(location: 0, length: 0))
        defer { harness.tearDown() }
        harness.view.layoutIfNeeded()
        let show = try XCTUnwrap(harness.view.subviews.compactMap { $0 as? DrawnCardButton }.first, "a row with Show")
        XCTAssertTrue(show.accessibilityActivate())
        func card() -> WebCard? { harness.view.subviews.compactMap { $0 as? WebCard }.first }
        func wait(_ height: CGFloat) -> CGFloat? {
            let deadline = Date().addingTimeInterval(60)
            while card()?.frame.height != height, Date() < deadline {
                EditorHarness.spin(0.1)
                harness.view.setNeedsLayout()
                harness.view.layoutIfNeeded()
            }
            return card()?.frame.height
        }
        XCTAssertEqual(wait(220), 220, "its two paragraphs and the margin between them")
        let web = try XCTUnwrap(card()?.subviews.compactMap { $0 as? WKWebView }.first)
        XCTAssertFalse(web.scrollView.isScrollEnabled, "nothing to scroll: the note scrolls under the finger")

        web.evaluateJavaScript("document.querySelector('p').style.height = '2000px'") { _, _ in }
        let cap = (harness.window.bounds.height * 2 / 3).rounded()
        XCTAssertEqual(wait(cap), cap, "two thirds of the screen at most")
        XCTAssertTrue(web.scrollView.isScrollEnabled, "and the rest is reached inside")

        let below = try XCTUnwrap(card()).frame.maxY
        harness.view.setContentOffset(CGPoint(x: 0, y: below + 100), animated: false)
        XCTAssertEqual(wait(cap), cap)
        let read = harness.view.contentOffset.y
        web.evaluateJavaScript("document.querySelector('p').style.height = '100px'") { _, _ in }
        XCTAssertEqual(wait(220), 220, "it closes")
        XCTAssertEqual(harness.view.contentOffset.y, read - (cap - 220), accuracy: 2, "the text being read stays where it is")
    }
}
