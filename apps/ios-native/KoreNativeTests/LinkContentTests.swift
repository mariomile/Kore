import XCTest
@testable import Kore_Native

/// What is read behind a shared link: an article out of its page, captions
/// into paragraphs, a post out of X's answer. Synthetic pages, no network.
final class LinkContentTests: XCTestCase {
    private let words = String(repeating: "General methods win in the end. ", count: 10)

    private func article(_ html: String) throws -> ArticleText? {
        ArticleText(html: Data(html.utf8), charset: "utf-8", url: try XCTUnwrap(URL(string: "https://example.com/posts/one")))
    }

    func testArticleWithoutThePageAroundIt() throws {
        let page = try XCTUnwrap(article("""
        <html><head><title>The lesson | Blog</title><meta property="og:title" content="The lesson">
        <meta name="author" content="Rich Sutton"><meta property="article:published_time" content="2019-03-13T08:00:00Z"></head>
        <body><nav><a href="/">Home</a></nav><article><h1>The lesson</h1><p>\(words)</p>
        <h2>Two &amp; more</h2><p>A <strong>bold</strong> <a href="/next">link</a>, <code>a*b</code> and 2*3.</p>
        <ul><li>One<ul><li>Inner</li></ul></li><li>Two<br></li><li> </li></ul><pre><code class="language-swift">let a = 1
        </code></pre><blockquote><p>Said</p></blockquote><img src="pic one.png" alt="A pic">
        <table><tr><th>A</th><th>B</th></tr><tr><td>1|2</td></tr></table>
        <script>alert(1)</script><aside>Subscribe</aside></article><footer>Terms</footer></body></html>
        """))
        XCTAssertEqual(page.author, "Rich Sutton")
        XCTAssertEqual(page.published, "2019-03-13T08:00:00Z")
        XCTAssertEqual(page.markdown, """
        \(words.trimmingCharacters(in: .whitespaces))

        ## Two & more

        A **bold** [link](https://example.com/next), `a*b` and 2\\*3.

        - One
          - Inner
        - Two

        ```swift
        let a = 1
        ```

        > Said

        ![A pic](https://example.com/posts/pic%20one.png)

        | A | B |
        | --- | --- |
        | 1\\|2 |  |
        """)
    }

    /// A wiki page as MediaWiki serves it: its notices, "[edit]" links and
    /// Wikidata pencils are not the article.
    func testAWikiPagesNoticesStayOut() throws {
        let page = try XCTUnwrap(article("""
        <html><head><meta name="generator" content="MediaWiki 1.45.0"></head><body><main><div id="siteSub" class="noprint">From the encyclopedia</div>
        <table class="box-Primary_sources plainlinks metadata ambox"><tr><td><a href="/wiki/File:Book.svg"><img src="/book.png"></a></td>
        <td>This article <b>relies on <a href="/wiki/R">references</a></b><br><i>Find sources:</i> <a href="/s">news</a></td></tr></table>
        <table class="infobox"><tr><td><a href="/wiki/File:Mark.svg"><img src="/mark.png" alt="Mark"></a></td></tr>
        <tr><th>Website</th><td>one<br>two <span class="noprint"><a href="/q"><img src="/pencil.png" alt="Edit this"></a></span></td></tr></table>
        <div class="mw-heading"><h2>History</h2><span class="mw-editsection"><span>[</span><a href="/edit">edit</a><span>]</span></span></div>
        <p>\(words)</p><div role="navigation" class="navbox"><table><tr><td>Related</td></tr></table></div>
        <div class="printfooter">Retrieved from here</div></main></body></html>
        """))
        XCTAssertEqual(page.markdown, """
        | ![Mark](https://example.com/mark.png) |  |
        | --- | --- |
        | Website | one two |

        ## History

        \(words.trimmingCharacters(in: .whitespaces))
        """)
    }

    func testOnlyAWikiLosesWhatItLeavesOutOfPrint() throws {
        let page = try XCTUnwrap(article("<html><body><main><p class=\"noprint\">A real line.</p><p>\(words)</p></main></body></html>"))
        XCTAssertTrue(page.markdown.hasPrefix("A real line."), page.markdown)
    }

    func testBylineFromJSONLD() throws {
        let page = try XCTUnwrap(article("""
        <html><head><meta property="article:author" content="https://facebook.com/someone"><script type="application/ld+json">
        {"@graph":[{"@type":"WebSite"},{"@type":"Article","datePublished":"2026-01-02","author":[{"name":"Ann"},{"name":"Bo"}]}]}</script></head>
        <body><main><p>\(words)</p></main></body></html>
        """))
        XCTAssertEqual(page.author, "Ann, Bo")
        XCTAssertEqual(page.published, "2026-01-02")
    }

    /// A page nested past any real article reads without a deep stack.
    func testADeeplyNestedPageStaysShallow() throws {
        let deep = String(repeating: "<div>", count: 5_000) + "<p>\(words)</p>" + String(repeating: "</div>", count: 5_000)
        _ = try article("<html><body><article>\(deep)</article></body></html>")
    }

    func testAWallIsNotAnArticle() throws {
        XCTAssertNil(try article("<html><body><p>Enable JavaScript to continue.</p></body></html>"))
    }

    func testLongTextIsCutAtAParagraph() {
        let paragraph = String(repeating: "a", count: 150_000)
        XCTAssertEqual(SourceNote.bounded(paragraph + "\n\n" + paragraph, to: LinkContent.longest), paragraph + "\n\n*Text cut at 200000 characters.*")
        XCTAssertEqual(SourceNote.bounded("short", to: LinkContent.longest), "short")
    }

    // MARK: Captions

    func testCaptionsAreOneParagraphPerMinute() {
        let xml = #"<transcript><text start="0.5" dur="2">Don&amp;#39;t</text><text start="30">go &amp;amp; stop</text><text start="61">Later</text><text start="3700"> </text><text start="3725">End</text></transcript>"#
        XCTAssertEqual(Captions.markdown(Captions.lines(Data(xml.utf8))), "[0:00] Don't go & stop\n\n[1:01] Later\n\n[1:02:05] End")
        XCTAssertEqual(Captions.lines(Data(#"<timedtext><body><p t="1500" d="10"><s>Hi</s><s> there</s></p></body></timedtext>"#.utf8)), [.init(start: 1.5, text: "Hi there")])
    }

    private func player(_ tracks: [(language: String, generated: Bool, name: String)], status: String = "OK") -> [String: Any] {
        ["playabilityStatus": ["status": status], "captions": ["playerCaptionsTracklistRenderer": ["captionTracks": tracks.map { track -> [String: Any] in
            var json: [String: Any] = ["baseUrl": "https://www.youtube.com/api/timedtext?lang=\(track.language)&fmt=srv3", "languageCode": track.language, "name": ["simpleText": track.name]]
            if track.generated { json["kind"] = "asr" }
            return json
        }]]]
    }

    func testTheTrackClosestToWhatIsSaid() {
        let both = CaptionTrack.best(in: player([("it", false, "Italian"), ("en", true, "English (auto-generated)"), ("en", false, "English")]))
        XCTAssertEqual(both?.name, "English")
        XCTAssertEqual(both?.url.absoluteString, "https://www.youtube.com/api/timedtext?lang=en")
        XCTAssertEqual(CaptionTrack.best(in: player([("it", false, "Italian"), ("en", true, "English (auto-generated)")]))?.name, "English (auto-generated)")
        XCTAssertEqual(CaptionTrack.best(in: player([("it", false, "Italian")]))?.name, "Italian")
        XCTAssertNil(CaptionTrack.best(in: player([])))
        XCTAssertNil(CaptionTrack.best(in: player([("en", false, "English")], status: "LOGIN_REQUIRED")))
    }

    // MARK: Post

    func testPostOutOfXsAnswer() throws {
        let post = try XCTUnwrap(XPostAnswer([
            "text": "Q&amp;A see https://t.co/a https://t.co/pic", "display_text_range": [0, 26], "created_at": "2026-02-02T23:30:00.000Z",
            "user": ["name": "Andrej Karpathy", "screen_name": "karpathy", "profile_image_url_https": "https://pbs.twimg.com/profile_images/1/face_normal.jpg"],
            "entities": ["urls": [["url": "https://t.co/a", "display_url": "example.com/vibe", "expanded_url": "https://example.com/vibe"]]],
            "mediaDetails": [["media_url_https": "https://pbs.twimg.com/media/a.jpg"]],
        ]))
        XCTAssertEqual(post.words, "Q&A see [example.com/vibe](https://example.com/vibe)")
        XCTAssertEqual(post.images, ["https://pbs.twimg.com/media/a.jpg"])
        XCTAssertEqual(post.posted, try Date("2026-02-02T23:30:00Z", strategy: .iso8601))
        XCTAssertFalse(post.isCut)
        XCTAssertNil(XPostAnswer(["tombstone": [:]]))
    }

    /// The same post from the source asked when X refuses.
    func testPostOutOfTheOtherAnswer() throws {
        let tweet: [String: Any] = [
            "id": "1", "created_timestamp": 1_770_075_000,
            "author": ["name": "Andrej Karpathy", "screen_name": "karpathy", "avatar_url": "https://pbs.twimg.com/profile_images/1/face_200x200.jpg"],
            "raw_text": ["text": "@ada Q&A see https://t.co/a https://t.co/pic", "display_text_range": [5, 44], "facets": [
                ["type": "url", "original": "https://t.co/a", "display": "example.com/vibe", "replacement": "https://example.com/vibe"],
                ["type": "media", "original": "https://t.co/pic"], ["type": "media", "original": "https://t.co/pic"],
            ]],
            "media": ["all": [["type": "photo", "url": "https://pbs.twimg.com/media/a.jpg?name=orig"],
                              ["type": "gif", "url": "https://video.twimg.com/b.mp4", "thumbnail_url": "https://pbs.twimg.com/b.jpg"]]],
        ]
        let post = try XCTUnwrap(XPostAnswer.asXAnswers(tweet).flatMap(XPostAnswer.init))
        XCTAssertEqual(post.words, "Q&A see [example.com/vibe](https://example.com/vibe)")
        XCTAssertEqual(post.images, ["https://pbs.twimg.com/media/a.jpg", "https://pbs.twimg.com/b.jpg"])
        XCTAssertEqual(post.handle, "karpathy")
        XCTAssertEqual(post.posted, Date(timeIntervalSince1970: 1_770_075_000))
        XCTAssertFalse(post.isCut)
    }

    /// A pasted post's read card takes the line just written, not an older one
    /// of the same post, nor the head of a card already read.
    func testAPastedPostsCardGoesOnItsOwnLine() throws {
        let url = "https://x.com/karpathy/status/1886192184808149383"
        let head = try XCTUnwrap(XPostCard.head(url))
        XCTAssertNil(XPostCard.head("https://x.com/karpathy"))
        let text = "\(head)\n\nBetween\n\n\(head)\n" as NSString
        let second = text.range(of: head, options: .backwards)
        XCTAssertEqual(XPostCard.place(of: head, in: text, near: second.location), second)
        XCTAssertEqual(XPostCard.place(of: head, in: text, near: 0)?.location, 0)
        XCTAssertNil(XPostCard.place(of: head, in: "\(head) more" as NSString, near: 0))
    }

    /// In an empty bullet the card takes the bullet's place, as deep as it was.
    func testACardGoesInAnEmptyBullet() throws {
        XCTAssertEqual(XPostCard.indent(ofEmptyBullet: "  - "), "  ")
        XCTAssertEqual(XPostCard.indent(ofEmptyBullet: "-"), "")
        XCTAssertEqual(XPostCard.indent(ofEmptyBullet: "\t* "), "\t")
        for line in ["- words", "- [ ] ", "1. ", "words", ""] { XCTAssertNil(XPostCard.indent(ofEmptyBullet: line), line) }
        XCTAssertEqual(XPostCard.indented("- A\n\n  > b\n  >\n  > c", by: "  "), "  - A\n\n    > b\n    >\n    > c")
        let head = try XCTUnwrap(XPostCard.head("https://x.com/karpathy/status/1886192184808149383"))
        let text = "- Parent\n  \(head)\n" as NSString
        XCTAssertEqual(XPostCard.place(of: "  " + head, in: text, near: 9)?.location, 9)
    }

    /// Words typed after a pasted post never join its quote.
    func testTheCaretLeavesThePastedCard() {
        let head = NSRange(location: 10, length: 5)
        let after = XPostCard.landing("the card", over: head, caret: NSRange(location: 15, length: 0))
        XCTAssertEqual(after.text, "the card\n\n")
        XCTAssertEqual(after.caret, NSRange(location: 20, length: 0))
        let above = XPostCard.landing("the card", over: head, caret: NSRange(location: 4, length: 2))
        XCTAssertEqual(above.text, "the card")
        XCTAssertEqual(above.caret, NSRange(location: 4, length: 2))
        XCTAssertEqual(XPostCard.landing("the card", over: head, caret: NSRange(location: 17, length: 0)).caret.location, 20)
    }

    func testPictureTypes() throws {
        XCTAssertEqual(XPostAnswer.imageExtension(try XCTUnwrap(URL(string: "https://pbs.twimg.com/media/b?format=png&name=large"))), "png")
        XCTAssertEqual(XPostAnswer.imageExtension(try XCTUnwrap(URL(string: "https://pbs.twimg.com/media/b.JPG"))), "jpg")
        XCTAssertEqual(XPostAnswer.imageExtension(try XCTUnwrap(URL(string: "https://pbs.twimg.com/media/b"))), "jpg")
    }
}
