import XCTest
import UIKit
@testable import Kore_Native

final class RichTextTests: XCTestCase {
    private func html(_ s: String) -> NSAttributedString {
        try! NSAttributedString(data: Data(s.utf8), options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
    }

    func testWebPageBecomesMarkdown() {
        let md = RichText.markdown(from: html("""
        <h1>Trip plan</h1><p>Book the <b>train</b> and read <a href="https://example.com/guide">the guide</a>, <i>slowly</i>.</p>
        <ul><li>Passport</li><li>Charger</li></ul><ol><li>Pack</li><li>Leave</li></ol><p>Use <code>gate 4</code> and <s>not 5</s>.</p>
        """))
        XCTAssertTrue(md.hasPrefix("# Trip plan\n\n"), md)
        XCTAssertTrue(md.contains("Book the **train** and read [the guide](https://example.com/guide), *slowly*."), md)
        XCTAssertTrue(md.contains("- Passport\n- Charger"), md)
        XCTAssertTrue(md.contains("1. Pack\n2. Leave"), md)
        XCTAssertTrue(md.contains("Use `gate 4` and ~~not 5~~."), md)
    }

    func testSecondLevelHeadingOverAList() {
        let source = html("<h2>Packing</h2><ul><li><b>Passport</b></li><li>See <a href=\"https://example.com/guide\">the guide</a></li></ul>")
        XCTAssertEqual(RichText.markdown(from: source), "## Packing\n\n- **Passport**\n- See [the guide](https://example.com/guide)")
    }

    func testNestedListsIndentWithTabs() {
        let md = RichText.markdown(from: html("<ul><li>Fruit<ul><li>Apple</li></ul></li><li>Bread</li></ul>"))
        XCTAssertEqual(md, "- Fruit\n\t- Apple\n- Bread")
    }

    func testCopyOutReadsCleanAndRich() {
        let note = "## Today\n\n- [ ] Call **Ada** about [the lease](https://x.io)\n- [x] Pay rent\n\t- Bank\n1. One\n\nSee [[Project Atlas|Atlas]] ==now==."
        let plain = RichText.plain(note)
        XCTAssertEqual(plain, "Today\n\n☐ Call Ada about the lease (https://x.io)\n☑ Pay rent\n  • Bank\n1. One\n\nSee Atlas now.")
        let html = RichText.html(note)
        XCTAssertTrue(html.contains("<h2>Today</h2>"), html)
        XCTAssertTrue(html.contains("<li>☐ Call <b>Ada</b> about <a href=\"https://x.io\">the lease</a></li>"), html)
        XCTAssertTrue(html.contains("<ul><li>Bank</li></ul>"), html)
        XCTAssertTrue(html.contains("<ol><li>One</li></ol>"), html)
        XCTAssertTrue(html.contains("<p>See Atlas <mark>now</mark>.</p>"), html)
    }

    @MainActor
    func testPasteboardRoundTrip() {
        RichText.copy("- [ ] Ship **it**")
        XCTAssertTrue(UIPasteboard.general.contains(pasteboardTypes: [RichText.markdownType]))
        XCTAssertNil(RichText.markdown(from: UIPasteboard.general), "a copy from Kore pastes back as its Markdown")
        XCTAssertEqual(UIPasteboard.general.data(forPasteboardType: RichText.markdownType).map { String(decoding: $0, as: UTF8.self) }, "- [ ] Ship **it**")
    }
}
