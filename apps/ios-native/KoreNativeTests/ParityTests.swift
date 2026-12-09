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

    func testXBylineReadsKoresCaptureLine() throws {
        let byline = try XCTUnwrap(XByline("- ![|40](assets/x-avatar-me.jpg) **Sam Rivera** [@sam](https://x.com/sam) [8 Dec 2026](https://x.com/sam/status/1) [[X posts]]"))
        XCTAssertEqual(byline.avatar, "assets/x-avatar-me.jpg")
        XCTAssertEqual(byline.name, "Sam Rivera")
        XCTAssertEqual(byline.handle, "@sam")
        XCTAssertEqual(byline.date, "8 Dec 2026")
        XCTAssertEqual(byline.pill, "X posts")
    }

    func testDailyTitleIsTaurisFormat() {
        let note = NoteSummary(path: "daily/2026-12-07.md", title: "2026-12-07", preview: "", modified: .now, folder: "daily")
        XCTAssertEqual(note.displayTitle, "Monday, December 7")
    }
}
