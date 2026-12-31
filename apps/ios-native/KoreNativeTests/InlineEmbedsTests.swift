import XCTest
@testable import Kore_Native

// A task that holds a post, a video or a picture: lists show its words and
// one short line for each, never the Markdown and the snapshot it is stored as.
final class InlineEmbedsTests: XCTestCase {
    private let post = #"![](https://x.com/ada/status/1868000000000000001?s=46)<!-- {"snapshot":{"kind":"x-post","data":{"id":"1868000000000000001","author":{"name":"Ada Lovelace","handle":"ada"},"body":[{"type":"text","text":"Notes on the engine\n\nPart (one)"}],"media":[{"type":"video","poster":"https://pbs.twimg.com/a.jpg","width":1678}]}}} -->"#
    private let video = #"![](https://www.youtube.com/watch?v=dQw4w9WgXcQ)<!-- {"snapshot":{"kind":"youtube-video","data":{"title":"A tour of the engine","author_name":"Ada"}}} -->"#

    private func task(_ content: String) -> TaskItem {
        let raw = "[ ] " + content
        return TaskItem(notePath: "Plan.md", offset: 2, raw: raw, text: "indexed", noteTitle: "Plan", noteModified: .distantPast)
    }

    func testAPostIsItsAuthorAndWords() {
        let item = task("Build a bar like \(post)")
        XCTAssertEqual(item.words, "Build a bar like")
        XCTAssertEqual(item.embeds, [InlineEmbed(kind: .post, label: "Ada Lovelace · Notes on the engine Part (one)")])
        XCTAssertEqual(item.label, "Build a bar like")
    }

    func testATaskThatIsOnlyAnEmbedStillReads() {
        XCTAssertEqual(task(video).words, "")
        XCTAssertEqual(task(video).label, "A tour of the engine")
        XCTAssertEqual(task("![](https://x.com/ada/status/1868000000000000001)").label, "Post by @ada", "no snapshot saved")
    }

    func testPicturesLeaveTheWords() {
        let item = task("Remove this column ![[Pasted image 20260712181836.png]], give the buttons room.")
        XCTAssertEqual(item.words, "Remove this column, give the buttons room.")
        XCTAssertEqual(item.embeds, [InlineEmbed(kind: .picture, label: "Image")])
        XCTAssertEqual(task("Search![[assets/new flow.png|300]] ![Old one](assets/a%20b.jpg)").embeds.map(\.label), ["new flow", "Old one"])
        XCTAssertEqual(task("Fix ![](<assets/my shot.png>)").embeds.map(\.label), ["my shot"])
        XCTAssertEqual(task("Type `![](a.png)` there").words, "Type ![](a.png) there", "code stays as written")
    }

    func testOtherEmbedsReadAsTheirName() {
        XCTAssertEqual(task("![[flow-memo.m4a|Call to transcribe]] today").words, "Call to transcribe today")
        XCTAssertEqual(task("Read ![[Project Atlas v1.2]]").words, "Read Project Atlas v1.2")
        XCTAssertEqual(task("Plain [link](https://a.b) and [[Ada|her]]").words, "Plain link and her")
        XCTAssertEqual(task("Plain").shownText, "indexed", "a task without embeds shows the index's text")
    }

    func testEditingHidesTheSnapshotAndSavingKeepsIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        let source = "# Plan\n\n- [ ] Build \(post) and \(video) ^em0001\n- [ ] Next\n"
        try source.write(to: root.appendingPathComponent("Plan.md"), atomically: true, encoding: .utf8)
        let item = try XCTUnwrap(vault.tasks(in: "Plan.md").first)
        XCTAssertFalse(item.editableWords.contains("<!--"), "the field never shows the stored data")
        XCTAssertFalse(item.editableWords.contains("^em0001"), "nor the id")

        let same = try vault.updateTask(item, text: item.editableWords, due: nil, time: nil, priority: 0).after
        XCTAssertEqual(same, source, "saving the words untouched writes the same note")

        let typed = item.editableWords.replacingOccurrences(of: "Build", with: "Ship").replacingOccurrences(of: " and ![](https://www.youtube.com/watch?v=dQw4w9WgXcQ)", with: "")
        let edited = try vault.updateTask(item, text: typed, due: nil, time: nil, priority: 1).after
        XCTAssertEqual(edited, "# Plan\n\n- [ ] ! Ship \(post) ^em0001\n- [ ] Next\n", "the post keeps its snapshot, the video went with its own")
    }

    func testAUsersOwnCommentIsEditable() {
        XCTAssertEqual(task("Call Ada <!-- after lunch -->").editableWords, "Call Ada <!-- after lunch -->")
        XCTAssertEqual(task("Call Ada <!-- after lunch -->").words, "Call Ada")
    }

    func testASnapshotStaysOnItsOwnEmbed() {
        let bare = "![](https://x.com/ada/status/1868000000000000001?s=46)"
        let both = "\(bare) then \(post)"
        XCTAssertEqual(InlineEmbeds.restoringSnapshots(in: "\(bare) then \(bare)", from: both), both)
        XCTAssertEqual(InlineEmbeds.restoringSnapshots(in: bare, from: both), post, "one of the two went")
        let cleaned = InlineEmbeds.restoringSnapshots(in: "![](https://x.com/ada/status/1868000000000000001)", from: post)
        XCTAssertTrue(cleaned.hasSuffix("-->"), "the same post under a shorter address")
        XCTAssertEqual(InlineEmbeds.restoringSnapshots(in: "![](https://x.com/bo/status/2)", from: post), "![](https://x.com/bo/status/2)", "another post")
    }

    func testAQuotedLineReadsWithoutStoredData() {
        XCTAssertEqual(InlineEmbeds.reading("- [ ] See [[Ada]] \(post), ![[shot.png]] and ![[Plan]] <!-- mine -->"),
                       "- [ ] See [[Ada]] “Ada Lovelace · Notes on the engine Part (one)”, and ![[Plan]] ")
        XCTAssertEqual(InlineEmbeds.reading("- Ask Atlas \(video) today"), "- Ask Atlas “A tour of the engine” today")
        let line = "- Ask Atlas \(video) today"
        let hit = UnlinkedMentions.occurrence(of: "Atlas", in: line)
        XCTAssertEqual(hit.map { QuotedSource(line).quote(ofWordsAt: $0).text }, "Ask Atlas “A tour of the engine” today")
        XCTAssertNil(UnlinkedMentions.occurrence(of: "tour of the engine", in: line), "a link is never written into the stored data")
    }
}
