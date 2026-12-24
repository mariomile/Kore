import XCTest
@testable import Kore_Native

/// Device feedback 2026-12-09: readable Kore Cloud errors, Tauri's backlink
/// block context, heading folds and the X byline.
final class ParityTests: XCTestCase {
    func testWorkerFailureReadsAsASentenceWithItsCloudflareCode() {
        let html = "<!DOCTYPE html><!--[if lt IE 7]> <html class=\"no-js ie6\"> ... Error 1101 Worker threw exception"
        let message = CloudError.http(500, html).errorDescription ?? ""
        XCTAssertEqual(message, "Kore Cloud had a problem (500, Cloudflare 1101). Kore tries again in a moment.")
        XCTAssertFalse(message.contains("<"))
        XCTAssertEqual(CloudError.http(500, "error code: 1101").errorDescription, "Kore Cloud had a problem (500, Cloudflare 1101). Kore tries again in a moment.")
        XCTAssertEqual(CloudError.http(502, "").errorDescription, "Kore Cloud had a problem (502). Kore tries again in a moment.")
        XCTAssertEqual(CloudError.http(409, "{\"error\":\"x\"}").errorDescription, "Kore Cloud answered with an error (409).")
        // The failing call is named, and the code is found deep in the page.
        let deep = "<!DOCTYPE html>" + String(repeating: "<meta x>", count: 200) + "<h1>Error 1102</h1>"
        XCTAssertEqual(CloudError.http(500, deep, path: "/sync/push?x=1").errorDescription, "Kore Cloud had a problem (/sync/push: 500, Cloudflare 1102). Kore tries again in a moment.")
    }

    func testBacklinkContextIsTheHeadingSection() {
        let lines = ["- [ ] Call the bank", "", "## [[Links]]", "", "- A post", "  - a note on it", "", "## Later", "words"]
        XCTAssertEqual(BlockContext.at(2, in: lines), "## [[Links]]\n\n- A post\n  - a note on it")
    }

    func testBacklinkContextIsTheItemWithChildrenUnderItsParent() {
        let lines = ["- Parent", "  - child [[Links]]", "    - grandchild", "  - sibling", "- Other"]
        XCTAssertEqual(BlockContext.at(1, in: lines), "- Parent\n  - child [[Links]]\n    - grandchild")
        XCTAssertEqual(BlockContext.at(0, in: ["- top [[Links]]", "  - under", "- next"]), "- top [[Links]]\n  - under")
    }

    func testBacklinkContextIsTheParagraph() {
        let lines = ["# Title", "", "First line", "second with [[Links]]", "", "Other"]
        XCTAssertEqual(BlockContext.at(3, in: lines), "First line\nsecond with [[Links]]")
    }

    func testHeadingSectionsAndKeys() {
        let text = "# Title\n## A\none\n### B\ntwo\n## A\nthree\n" as NSString
        let sections = HeadingFolds.sections(text)
        XCTAssertEqual(sections.map(\.key), ["2:A:0", "3:B:0", "2:A:1"])
        XCTAssertEqual(text.substring(with: sections[0].body), "one\n### B\ntwo\n")
        XCTAssertEqual(text.substring(with: sections[2].body), "three\n")
    }

    /// The title after frontmatter never folds the note: its chevron is the
    /// properties', drawn only while the note has some.
    @MainActor
    func testTheTitlesChevronFoldsTheProperties() throws {
        let text = "---\ntags: [project]\n---\n# Atlas\n\nWords.\n\n## Plan\nMore.\n"
        let ns = text as NSString
        let styler = MarkdownStyler()
        let storage = NSTextStorage(string: text)
        styler.restyleAll(storage)
        let title = try XCTUnwrap(styler.titleLineRange(in: ns))
        XCTAssertEqual(HeadingFolds.sections(ns, title: title).map(\.key), ["2:Plan:0"])
        func mark() -> FoldMark? { storage.attribute(.koreFold, at: title.location, effectiveRange: nil) as? FoldMark }
        XCTAssertNil(mark(), "nothing to fold, no chevron")
        styler.setTitleFold(true, in: storage)
        XCTAssertEqual(mark()?.key, HeadingFolds.properties)
        XCTAssertEqual(mark()?.folded, true)
        styler.setTitleFold(false, in: storage)
        XCTAssertEqual(mark()?.folded, false)
    }

    func testXBylineReadsKoresCaptureLine() throws {
        let byline = try XCTUnwrap(XByline("- ![|40](assets/x-avatar-me.jpg) **Sam Rivera** [@sam](https://x.com/sam) [8 Dec 2026](https://x.com/sam/status/1) [[X posts]]"))
        XCTAssertEqual(byline.avatar, "assets/x-avatar-me.jpg")
        XCTAssertEqual(byline.name, "Sam Rivera")
        XCTAssertEqual(byline.handle, "@sam")
        XCTAssertEqual(byline.date, "8 Dec 2026")
    }

    /// A post saved without its day has only the handle: "Post on X" is the
    /// words of its link, not a day.
    func testXBylineWithoutADay() throws {
        let line = "- **Sam Rivera** [@sam](https://x.com/sam) [Post on X](https://x.com/sam/status/1) [[X posts]]"
        XCTAssertNil(try XCTUnwrap(XByline(line)).date)
    }

    func testDailyTitleIsTaurisFormat() {
        let note = NoteSummary(path: "daily/2026-12-07.md", title: "2026-12-07", preview: "", modified: .now, folder: "daily")
        XCTAssertEqual(note.displayTitle, "Monday, December 7")
    }

    /// Tauri's `formatDateChip`: an absolute date, the weekday this year.
    func testDateChipsReadAsTauriDates() {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let today = f.date(from: "2026-12-09")!
        XCTAssertEqual(EditorSyntax.dateChipLabel("2026-12-10", today: today), "Thu, Dec 10")
        XCTAssertEqual(EditorSyntax.dateChipLabel("2026-12-09", today: today), "Wed, Dec 9")
        XCTAssertEqual(EditorSyntax.dateChipLabel("2027-01-04", today: today), "Jan 4, 2027")
        XCTAssertNil(EditorSyntax.dateChipLabel("2026-13-40", today: today))
        // The lists keep relative words; only the editor chip is absolute.
        XCTAssertEqual(EditorSyntax.relativeDateLabel("2026-12-10", today: today), "Tomorrow")
        XCTAssertEqual(EditorSyntax.relativeDateLabel("2026-12-09", today: today), "Today")
        XCTAssertEqual(EditorSyntax.relativeDateLabel("2026-12-12", today: today), "Saturday")
        XCTAssertEqual(EditorSyntax.relativeDateLabel("2027-01-04", today: today), "Jan 4, 2027")
    }

    /// A line right under a list item, with no blank line, belongs to it
    /// (CommonMark lazy continuation); a blank line or a heading ends it.
    func testLazyContinuationTakesTheItemAbove() {
        let text = "- [ ] Check numbers\nLunch with Ada\nand Grace\n\nPlain\n  - nested\nmore\n## H\nafter" as NSString
        let line = { (s: String) in text.paragraphRange(for: text.range(of: s)) }
        XCTAssertEqual(MarkdownStyler.lazyDepth(text, line("Lunch with Ada")), 0)
        XCTAssertEqual(MarkdownStyler.lazyDepth(text, line("and Grace")), 0)
        XCTAssertNil(MarkdownStyler.lazyDepth(text, line("Plain")))
        XCTAssertEqual(MarkdownStyler.lazyDepth(text, line("more")), 1)
        XCTAssertNil(MarkdownStyler.lazyDepth(text, line("after")))
        XCTAssertTrue(MarkdownStyler.continues(text, line("- [ ] Check")))
        XCTAssertFalse(MarkdownStyler.continues(text, line("and Grace")))
    }

    /// A 5xx shows the server's short reason, never an HTML page.
    func testServerReasonInTheSyncError() {
        XCTAssertEqual(CloudError.reason("{\"error\":\"D1 is overloaded\"}"), "D1 is overloaded")
        XCTAssertEqual(CloudError.reason("Service Unavailable"), "Service Unavailable")
        XCTAssertNil(CloudError.reason("<!DOCTYPE html><h1>Error 1102</h1>"))
        XCTAssertNil(CloudError.reason("error code: 1101"))
        let quota = "Kore Cloud used up Cloudflare's free daily database allowance. It starts again at 00:00 UTC, or right away on Workers Paid."
        XCTAssertEqual(CloudError.reason("{\"error\":\"\(quota)\"}"), quota)
        XCTAssertEqual(CloudError.http(503, "{\"error\":\"D1 is overloaded\"}", path: "/sync/changes?since=1").errorDescription,
                       "Kore Cloud had a problem (/sync/changes: 503: D1 is overloaded). Kore tries again in a moment.")
    }

    /// A line under a list item that is a table row, rule or heading is not
    /// its continuation, and the item keeps its gap.
    func testLazyContinuationStopsAtBlocks() {
        let text = "- item\n## Heading\n- two\n| a | b |\n---\ntags:\n  - x\n---\nText" as NSString
        let line = { (s: String) in text.paragraphRange(for: text.range(of: s)) }
        XCTAssertNil(MarkdownStyler.lazyDepth(text, line("## Heading")))
        XCTAssertFalse(MarkdownStyler.continues(text, line("- item")))
        XCTAssertFalse(MarkdownStyler.continues(text, line("- two")))
        XCTAssertNil(MarkdownStyler.lazyDepth(text, line("Text")))
    }

    /// A styling pass shares its lazy walks: every line reads the same with
    /// the shared walks as alone, in order, the 30-line cap included.
    func testSharedLazyWalksMatchSingleWalks() {
        let tail = (1...34).map { "line \($0)" }.joined(separator: "\n")
        let text = "- [ ] Check\nLunch\nand Grace\n\nPlain\n  - nested\nmore\n## H\nafter\n- top\n\(tail)\n- next\nend" as NSString
        var lines: [NSRange] = []
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byParagraphs) { _, range, _, _ in lines.append(range) }
        let walks = LazyWalks()
        for line in lines {
            XCTAssertEqual(MarkdownStyler.lazyDepth(text, line, walks: walks), MarkdownStyler.lazyDepth(text, line), text.substring(with: line))
            XCTAssertEqual(MarkdownStyler.continues(text, line, walks: walks), MarkdownStyler.continues(text, line), text.substring(with: line))
        }
        // The cap: 30 lines under an item still belong to it, the 31st does not.
        XCTAssertEqual(MarkdownStyler.lazyDepth(text, text.paragraphRange(for: text.range(of: "line 30\n"))), 0)
        XCTAssertNil(MarkdownStyler.lazyDepth(text, text.paragraphRange(for: text.range(of: "line 31\n"))))
    }
}
