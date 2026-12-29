import AppKit
import XCTest
@testable import Kore_Native

/// A line that is one video, audio or PDF file, or one YouTube Preview, is a
/// card in the note (Tauri's vault-media and youtube-preview plugins).
@MainActor final class MediaEmbedTests: XCTestCase {
    private let id = "aircAruvnKk"
    private lazy var preview = "![](https://www.youtube.com/watch?v=\(id))<!-- {\"snapshot\":{\"kind\":\"youtube-video\",\"data\":{\"title\":\"Networks\",\"author_name\":\"Flow\"}}} -->"

    private func styled(_ text: String) -> (MacMarkdownStyler, NSTextStorage) {
        let styler = MacMarkdownStyler()
        // The vault holds every file but `gone.mp4`.
        styler.imageURL = { $0.contains("gone") ? nil : URL(fileURLWithPath: "/vault/" + $0) }
        let storage = NSTextStorage()
        storage.delegate = styler
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: text)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        return (styler, storage)
    }

    private func block(_ storage: NSTextStorage, at needle: String) -> MacEmbedBlock? {
        storage.attribute(.macEmbed, at: (storage.string as NSString).range(of: needle).location, effectiveRange: nil) as? MacEmbedBlock
    }

    func testKeptPlayersFollowAttributeChangesAndDeletions() throws {
        let (styler, storage) = styled("![[clip.mp4]]\n")
        let clip = try XCTUnwrap(block(storage, at: "![[clip"))
        let line = NSRange(location: 0, length: storage.length)
        XCTAssertTrue(styler.blocksInNote(storage).contains(clip))
        storage.removeAttribute(.macEmbed, range: line)
        XCTAssertTrue(styler.blocksInNote(storage).isEmpty)
        storage.addAttribute(.macEmbed, value: clip, range: line)
        XCTAssertTrue(styler.blocksInNote(storage).contains(clip))
        storage.replaceCharacters(in: line, with: "")
        XCTAssertTrue(styler.blocksInNote(storage).isEmpty)
    }

    func testAFileOnItsOwnLinePlaysInTheNote() throws {
        let (_, storage) = styled("# Files\n\n![[clip.mp4]]\n\n![Call](assets/memo.m4a)\n\n![[gone.mp4]]\n\nSee ![[inline.mp4]] here.\n\n![[docs/paper.pdf|Paper]]\n\n![[gone.pdf]]\n\n```\n![[code.mp4]]\n```\n")
        guard case .media(let clip, .video, _) = try XCTUnwrap(block(storage, at: "![[clip")).kind else { return XCTFail("a video card") }
        XCTAssertEqual(clip.path, "/vault/clip.mp4")
        guard case .media(let memo, .audio, let name) = try XCTUnwrap(block(storage, at: "![Call")).kind else { return XCTFail("an audio card") }
        XCTAssertEqual(memo.path, "/vault/assets/memo.m4a")
        XCTAssertEqual(name, "Call", "the words its line gives it")
        XCTAssertNil(block(storage, at: "![[gone"), "a file the vault does not hold stays as typed")
        XCTAssertNil(block(storage, at: "![[inline"), "a file inside a sentence stays text")
        guard case .pdf(let paper, let embed) = try XCTUnwrap(block(storage, at: "![[docs/paper")).kind else { return XCTFail("a PDF card") }
        XCTAssertEqual(paper.path, "/vault/docs/paper.pdf")
        XCTAssertEqual(embed.name, "Paper")
        XCTAssertNil(block(storage, at: "![[gone.pdf"), "nor a card for a PDF the vault does not hold")
        XCTAssertNil(block(storage, at: "![[code"), "code stays code")
    }

    /// Tauri's iframe-card-plugin.ts: only a line that is one https iframe,
    /// a private note's too, since nothing is asked before Show.
    func testAPastedIframeIsARowUntilShow() throws {
        let tag = #"<iframe src="https://www.maps.test/a?b=1&amp;c=2" title="Ada&#39;s map" height="320"></iframe>"#
        let (styler, storage) = styled("---\nprivate: true\n---\n# Pages\n\n\(tag)\n\n<iframe src='https://www.charts.test/x'></iframe>\n\n<iframe src=\"http://plain.test\"></iframe>\n\nSee <iframe src=\"https://inline.test\"></iframe> here.\n\n- \(tag)\n")
        let map = try XCTUnwrap(block(storage, at: tag))
        guard case .page(let frame) = map.kind else { return XCTFail("an iframe card") }
        XCTAssertEqual(frame.url, "https://www.maps.test/a?b=1&c=2")
        XCTAssertEqual(frame.name, "Ada's map")
        XCTAssertEqual(frame.height, 320)
        XCTAssertEqual(map.height, MacEmbedBlock.noticeHeight, "a row, not a frame, until Show")
        guard case .page(let chart) = try XCTUnwrap(block(storage, at: "<iframe src='")).kind else { return XCTFail("single quotes do too") }
        XCTAssertEqual(chart.name, "charts.test", "a frame with no title goes by its site")
        XCTAssertNil(block(storage, at: "<iframe src=\"http:"), "only an https page")
        XCTAssertNil(block(storage, at: "See <iframe"), "one inside a sentence stays text")
        let item = try XCTUnwrap(block(storage, at: "- <iframe"))
        XCTAssertGreaterThan(item.indent, 0, "under the item's words")
        styler.embedMeasured(map, height: 320, in: storage)
        XCTAssertEqual(item.height, MacEmbedBlock.noticeHeight, "Show on one leaves its twin a row")
        let page = try XCTUnwrap(block(storage, at: "<iframe src='"))
        page.show()
        for width in [512.0, 400.0] {
            styler.setColumnWidth(width, in: storage)
            XCTAssertEqual(page.height, width * 9 / 16, "one with no height is 16:9, whatever the window is resized to")
        }
    }

    /// The page can't leave its frame, nor its address the attribute it is in.
    func testAnIframesPageIsSandboxed() {
        let page = WebEmbedPage.frame(url: "https://maps.test/?a=1&copy=2", title: "\"><script>x</script>")
        XCTAssertTrue(page.contains(#"src="https://maps.test/?a=1&amp;copy=2" title="&quot;>&lt;script>x&lt;/script>""#))
        XCTAssertTrue(page.contains(#"sandbox="allow-scripts allow-same-origin allow-popups allow-popups-to-escape-sandbox allow-presentation allow-forms""#))
        XCTAssertFalse(page.contains("top-navigation"))
    }

    /// Tauri draws a player in every block: a bullet's, a task's, a quote's,
    /// and with the syntax always shown.
    func testAPlayerSitsInAListItem() throws {
        let (_, storage) = styled("# List\n\n- ![[clip.mp4]]\n- [ ] ![[memo.m4a|Call]]\n\n> ![A talk](https://youtu.be/\(id))<!-- {\"snapshot\":{\"kind\":\"youtube-video\",\"data\":{\"title\":\"Networks\"}}} -->\n\n> [!note] Aside\n> ![[quoted.mp4]]\n")
        XCTAssertGreaterThan(try XCTUnwrap(block(storage, at: "![[clip")).indent, 0, "under the item's words")
        XCTAssertNotNil(block(storage, at: "![[memo"))
        XCTAssertNotNil(block(storage, at: "![A talk")?.video)
        XCTAssertNil(block(storage, at: "![[quoted"), "a callout is one card already")
        let text = storage.string as NSString
        let task = text.range(of: "- [ ]").location
        XCTAssertNotNil(storage.attribute(.macMarker, at: task, effectiveRange: nil), "the task keeps its box")
        XCTAssertNotNil(storage.attribute(.macTask, at: task, effectiveRange: nil))
    }

    func testAVideoPreviewShowsItsSavedMoments() throws {
        let (styler, storage) = styled("# Talk\n\n\(preview)\n\n- [1:30](https://youtu.be/\(id)?t=90) Intro\n")
        let video = try XCTUnwrap(block(storage, at: "![]")?.video)
        XCTAssertEqual(video.source.video.title, "Networks")
        XCTAssertEqual(video.moments.map(\.seconds), [90])
        // Words typed on the moment, a beat later.
        storage.replaceCharacters(in: (storage.string as NSString).range(of: "Intro"), with: "Backprop")
        styler.refreshMoments(in: storage)
        XCTAssertEqual(video.moments.map(\.label), ["Backprop"])
        XCTAssertTrue(block(storage, at: "![]")?.video === video, "the playing card stays")
    }

    /// A private note asks the web for nothing: a saved snapshot draws, a bare address stays text.
    func testAPrivateNoteFetchesNoPoster() throws {
        let head = "---\nprivate: true\n---\n# Talk\n\n"
        let saved = try XCTUnwrap(block(styled(head + preview + "\n").1, at: "![]")?.video)
        XCTAssertFalse(saved.source.remote)
        XCTAssertNil(block(styled(head + "![](https://youtu.be/\(id))\n").1, at: "![]"))
    }

    func testOnePlayerAtATime() {
        let first = NSObject(), second = NSObject()
        var stopped: [String] = []
        MacPlayback.claim(first) { stopped.append("first") }
        MacPlayback.claim(first) { stopped.append("first") }
        XCTAssertEqual(stopped, [], "playing on is not a new player")
        MacPlayback.claim(second) { stopped.append("second") }
        XCTAssertEqual(stopped, ["first"])
        MacPlayback.release(first)
        MacPlayback.claim(first) { stopped.append("first") }
        XCTAssertEqual(stopped, ["first", "second"], "a player that already stopped releases nothing")
        MacPlayback.release(first)
    }
}
