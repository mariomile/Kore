import XCTest
@testable import Kore_Native

/// GitHub as the tests see it: every request to it stops here, so none
/// leaves the machine.
private final class FakeGitHub: URLProtocol {
    struct Call { let method: String; let path: String; let body: String; let auth: String? }
    nonisolated(unsafe) static var calls: [Call] = []
    /// Answers a call on the loading thread; what the user does meanwhile goes in here.
    nonisolated(unsafe) static var answer: (Call) -> (Int, String) = { _ in (500, "{}") }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "api.github.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        // The body reaches a protocol as a stream.
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let read = stream.read(&buffer, maxLength: buffer.count), read > 0 { data.append(buffer, count: read) }
            stream.close()
        }
        let call = Call(method: request.httpMethod ?? "", path: request.url!.path, body: String(decoding: data, as: UTF8.self),
                        auth: request.value(forHTTPHeaderField: "Authorization"))
        Self.calls.append(call)
        let (status, body) = Self.answer(call)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// The note menu's private link, against a fake GitHub.
@MainActor
final class PrivateLinkTests: XCTestCase {
    private let created = #"{"id": "g1", "html_url": "https://gist.github.com/g1"}"#
    private let record = NoteGist.Record(id: "g1", url: "https://gist.github.com/g1", file: "Case.md", hash: "x")

    override func setUp() async throws {
        FakeGitHub.calls = []
        URLProtocol.registerClass(FakeGitHub.self)
    }

    override func tearDown() async throws {
        URLProtocol.unregisterClass(FakeGitHub.self)
    }

    func testTheRecordRoundTripsAndLeavesTheOtherKeys() {
        let text = "---\ntags: [idea]\n---\n# Case\n"
        let with = NoteGist.setting(record, in: text)
        XCTAssertEqual(NoteGist.record(in: with), record)
        XCTAssertTrue(with.contains("tags: [idea]"), with)
        XCTAssertEqual(NoteGist.setting(nil, in: with), text)
        XCTAssertEqual(NoteGist.setting(nil, in: NoteGist.setting(record, in: "Plain\n")), "Plain\n")
    }

    /// A gist online must stay in reach whatever else the properties hold.
    func testAMistakeInAnotherPropertyKeepsTheLink() {
        for line in ["title: a: b", "a: [1", "\tx: 1"] {
            let text = NoteGist.setting(record, in: "---\n\(line)\n---\nWords")
            XCTAssertTrue(NoteFrontmatter(text).entries.isEmpty, "unreadable: \(line)")
            XCTAssertEqual(NoteGist.record(in: text), record, line)
        }
    }

    func testPublishingRecordsTheGistInTheTextAsItIsNow() async {
        let h = EditorHarness("# Case\n\nFirst|")
        defer { h.tearDown() }
        h.coordinator.chrome.title = "Case"
        let created = self.created
        FakeGitHub.answer = { _ in
            // The user keeps typing while GitHub answers.
            DispatchQueue.main.sync { MainActor.assumeIsolated { h.type(" more") } }
            return (201, created)
        }
        await h.coordinator.chrome.publishLink(token: { "test-token" })

        XCTAssertEqual(FakeGitHub.calls.map(\.method), ["POST"])
        XCTAssertEqual(FakeGitHub.calls.first?.path, "/gists")
        XCTAssertEqual(FakeGitHub.calls.first?.auth, "Bearer test-token")
        XCTAssertTrue(FakeGitHub.calls.first?.body.contains("\"public\":false") == true, "a secret gist")
        XCTAssertTrue(h.text.hasSuffix("# Case\n\nFirst more"), "what was typed meanwhile stays, got \(h.text)")
        let kept = NoteGist.record(in: h.text)
        XCTAssertEqual(kept?.url, "https://gist.github.com/g1")
        XCTAssertEqual(kept?.file, "Case.md")
        XCTAssertEqual(kept?.hash, NoteGist.bodyHash("# Case\n\nFirst"), "the hash is of what GitHub has, so the note reads as changed since")
        XCTAssertEqual(UIPasteboard.general.string, "https://gist.github.com/g1")
        XCTAssertNil(h.coordinator.chrome.linkBusy)
        h.save()
        XCTAssertEqual(NoteGist.record(in: h.file), kept, "saved as any edit")
        let deadline = Date().addingTimeInterval(2)
        // Awaited, not spun: an async test holds the main queue the answer comes on.
        while !h.coordinator.chrome.link.stale, Date() < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(h.coordinator.chrome.link, .init(gist: kept, isPrivate: false, stale: true), "the menu offers to update it")
        h.undo()
        XCTAssertEqual(NoteGist.record(in: h.text), kept, "the gist is live: Undo keeps its record")
        XCTAssertTrue(h.text.hasSuffix("# Case\n\nFirst more"), "and never undoes typing at places that moved, got \(h.text)")
        let published = h.text
        h.type("!")
        h.undo()
        XCTAssertEqual(h.text, published, "what is typed after it is undone as ever")
    }

    func testUndoNeverBringsBackADeletedLink() async {
        let h = EditorHarness(raw: NoteGist.setting(record, in: "# Case\n\nFirst"), selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        h.type(" more")
        FakeGitHub.answer = { _ in (204, "") }
        await h.coordinator.chrome.unpublishLink(token: { "test-token" })
        XCTAssertEqual(h.text, "# Case\n\nFirst more")
        h.undo()
        XCTAssertEqual(h.text, "# Case\n\nFirst more")
    }

    func testRestoringAVersionKeepsTheLinkTheNoteHasNow() {
        let old = NoteGist.Record(id: "g0", url: "https://gist.github.com/g0", file: "Old.md", hash: "y")
        let h = EditorHarness(raw: NoteGist.setting(record, in: "New words"), selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        h.coordinator.chrome.restoreVersion("Old words")
        XCTAssertEqual(h.text, NoteGist.setting(record, in: "Old words"))
        // Two restores in one turn of the run loop are one step of Undo.
        EditorHarness.spin(0.05)
        h.coordinator.chrome.restoreVersion(NoteGist.setting(old, in: "Older words"))
        XCTAssertEqual(h.text, NoteGist.setting(record, in: "Older words"))
        h.undo()
        XCTAssertEqual(h.text, NoteGist.setting(record, in: "Old words"), "a restore is undone as any edit")

        let plain = EditorHarness("New words|")
        defer { plain.tearDown() }
        plain.coordinator.chrome.restoreVersion(NoteGist.setting(old, in: "Old words"))
        XCTAssertEqual(plain.text, "Old words", "a link deleted since doesn't come back")
    }

    func testPublishingAgainUpdatesTheSameGist() async {
        let h = EditorHarness(raw: NoteGist.setting(record, in: "# Case\n\nNew words"), selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        h.coordinator.chrome.title = "Renamed"
        let created = self.created
        FakeGitHub.answer = { _ in (200, created) }
        await h.coordinator.chrome.publishLink(token: { "test-token" })
        XCTAssertEqual(FakeGitHub.calls.map(\.method), ["PATCH"])
        XCTAssertEqual(FakeGitHub.calls.first?.path, "/gists/g1")
        XCTAssertEqual(NoteGist.record(in: h.text)?.file, "Renamed.md")
        XCTAssertEqual(NoteGist.record(in: h.text)?.hash, NoteGist.bodyHash("# Case\n\nNew words"))
    }

    /// The note's page as the app sets it up, over `h`'s vault.
    private func page(_ h: EditorHarness) -> NoteChromeModel {
        let chrome = h.coordinator.chrome
        chrome.path = h.path
        chrome.vault = h.vault
        chrome.store = VaultStore(vault: h.vault, id: "device:Vaults/Link-\(UUID().uuidString.prefix(6))")
        return chrome
    }

    /// GitHub makes the gist, and `meanwhile` happens before it answers.
    private func publish(_ chrome: NoteChromeModel, deleting: Int = 204, meanwhile: @escaping @MainActor () async -> Void) async {
        let created = self.created
        FakeGitHub.answer = { call in
            if call.method == "DELETE" { return (deleting, "") }
            let done = DispatchSemaphore(value: 0)
            Task { @MainActor in
                await meanwhile()
                chrome.settle = { _ in }
                done.signal()
            }
            done.wait()
            return (201, created)
        }
        await chrome.publishLink(token: { "test-token" })
    }

    func testANoteClosedMeanwhileStillGetsItsLink() async {
        let h = EditorHarness("# Case\n\nFirst|")
        defer { h.tearDown() }
        await publish(page(h)) { h.type(" more") }
        XCTAssertEqual(FakeGitHub.calls.map(\.method), ["POST"], "the gist stays")
        XCTAssertEqual(NoteGist.record(in: h.file)?.id, "g1", h.file)
        XCTAssertEqual(UIPasteboard.general.string, "https://gist.github.com/g1")
        // An editor still open on the file, with typing not saved yet: both land.
        EditorHarness.spin(0.05)
        XCTAssertEqual(NoteGist.record(in: h.text)?.id, "g1", h.text)
        h.save()
        XCTAssertEqual(NoteGist.record(in: h.file)?.id, "g1", h.file)
        XCTAssertTrue(h.file.hasSuffix("# Case\n\nFirst more"), h.file)
    }

    func testANoteRenamedMeanwhileGetsItsLinkAtItsNewPath() async throws {
        let h = EditorHarness("Words|")
        defer { h.tearDown() }
        let chrome = page(h)
        let store = try XCTUnwrap(chrome.store), note = try XCTUnwrap(h.vault.summary(of: h.path))
        await publish(chrome) { _ = try? await store.rename(note, to: "Moved") }
        XCTAssertEqual(FakeGitHub.calls.map(\.method), ["POST"])
        XCTAssertEqual(NoteGist.record(in: try h.vault.read("notes/Moved.md"))?.id, "g1")
        XCTAssertEqual(h.file, "", "nothing is written at the old path")
    }

    func testANoteDeletedMeanwhileTakesItsGistWithIt() async throws {
        for (status, reason) in [(204, "The note was deleted, so its link was deleted."),
                                 (500, "The note was deleted but its private link is still online. Its link is copied: delete it on GitHub.")] {
            FakeGitHub.calls = []
            let h = EditorHarness("Words|")
            defer { h.tearDown() }
            let chrome = page(h)
            let store = try XCTUnwrap(chrome.store), note = try XCTUnwrap(h.vault.summary(of: h.path))
            await publish(chrome, deleting: status) { _ = try? await store.trash(note) }
            XCTAssertEqual(FakeGitHub.calls.map(\.method), ["POST", "DELETE"])
            XCTAssertEqual(FakeGitHub.calls.last?.path, "/gists/g1")
            XCTAssertEqual(Operations.shared.items.last?.message, reason)
            XCTAssertEqual(h.file, "", "and the note stays deleted")
        }
    }

    /// Locked while it was on its way: the new gist goes again.
    func testANoteLockedMeanwhileTakesItsGistWithIt() async {
        let h = EditorHarness("Words|")
        defer { h.tearDown() }
        let chrome = page(h)
        await publish(chrome) { chrome.edit { NoteText.settingProperty($0, key: "private", value: .bool(true)) } }
        XCTAssertEqual(FakeGitHub.calls.map(\.method), ["POST", "DELETE"])
        XCTAssertEqual(Operations.shared.items.last?.message, "The note was locked, so its link was deleted.")
        XCTAssertNil(NoteGist.record(in: h.text))
    }

    /// Locked, then closed and renamed before GitHub answers: the new gist goes too.
    func testANoteLockedAndClosedMeanwhileTakesItsGistWithIt() async throws {
        let h = EditorHarness("Words|")
        defer { h.tearDown() }
        let chrome = page(h)
        let store = try XCTUnwrap(chrome.store), note = try XCTUnwrap(h.vault.summary(of: h.path))
        await publish(chrome) {
            chrome.edit { NoteText.settingProperty($0, key: "private", value: .bool(true)) }
            h.save()
            chrome.edit = { _ in }
            _ = try? await store.rename(note, to: "Moved")
        }
        XCTAssertEqual(FakeGitHub.calls.map(\.method), ["POST", "DELETE"])
        XCTAssertNil(NoteGist.record(in: try h.vault.read("notes/Moved.md")))
    }

    /// Locked while the sign-in was renewed: nothing is sent.
    func testANoteLockedBeforeTheSignInIsReadyNeverLeaves() async {
        let h = EditorHarness("Words|")
        defer { h.tearDown() }
        let chrome = page(h)
        await chrome.publishLink(token: {
            chrome.edit { NoteText.settingProperty($0, key: "private", value: .bool(true)) }
            return "test-token"
        })
        XCTAssertTrue(FakeGitHub.calls.isEmpty)
        XCTAssertEqual(Operations.shared.items.last?.message, NoteGist.Failure.privateNote.localizedDescription)
    }

    /// Closed, renamed and opened again while it publishes: the new page
    /// knows, and a second tap sends nothing.
    func testTheNoteOpenedAgainMeanwhileSendsNoSecondGist() async throws {
        let h = EditorHarness("Words|")
        defer { h.tearDown() }
        let chrome = page(h)
        let store = try XCTUnwrap(chrome.store), note = try XCTUnwrap(h.vault.summary(of: h.path))
        await publish(chrome) {
            _ = try? await store.rename(note, to: "Moved")
            let again = NoteChromeModel()
            again.path = "notes/Moved.md"
            again.vault = h.vault
            again.store = store
            XCTAssertEqual(again.linkBusy, "Sharing…")
            await again.publishLink(token: { "test-token" })
        }
        XCTAssertEqual(FakeGitHub.calls.map(\.method), ["POST"])
        XCTAssertNil(store.linkWork(on: "notes/Moved.md"), "and it is free again after")
    }

    /// The shapes Tauri's YAML writer gives a record: a long name folded over
    /// two lines, one that starts with a quote, an id of digits only.
    func testARecordTauriWroteIsReadWhole() {
        func file(_ lines: String, id: String = "0a1b2c") -> NoteGist.Record? {
            NoteGist.record(in: "---\ngist:\n  id: \(id)\n  url: https://gist.github.com/x\n  file: \(lines)\n  hash: \"0011223344556677\"\n---\nWords")
        }
        XCTAssertEqual(file("Quarterly planning notes and the many open questions that\n    we still have to answer.md")?.file, "Quarterly planning notes and the many open questions that we still have to answer.md")
        XCTAssertEqual(file("'\"Deep work\" notes.md'")?.file, "\"Deep work\" notes.md")
        XCTAssertEqual(file("A.md", id: "12345")?.id, "12345")
        XCTAssertNil(file("A.md", id: "abc/star"), "never another address on GitHub")
    }

    func testALockedOrEmptyNoteNeverReachesGitHub() async {
        for (text, reason) in [("---\nprivate: true\n---\nSecret", NoteGist.Failure.privateNote), ("", NoteGist.Failure.empty)] {
            let h = EditorHarness(raw: text, selection: NSRange(location: 0, length: 0))
            await h.coordinator.chrome.publishLink(token: { "test-token" })
            XCTAssertTrue(FakeGitHub.calls.isEmpty, text)
            XCTAssertEqual(Operations.shared.items.last?.label, "Sharing the private link")
            XCTAssertEqual(Operations.shared.items.last?.message, reason.localizedDescription)
            XCTAssertNil(NoteGist.record(in: h.text))
            h.tearDown()
        }
    }

    func testUnpublishingDeletesTheGistThenItsRecord() async {
        let h = EditorHarness(raw: NoteGist.setting(record, in: "# Case\n"), selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        FakeGitHub.answer = { _ in (403, "") }
        await h.coordinator.chrome.unpublishLink(token: { "test-token" })
        XCTAssertEqual(NoteGist.record(in: h.text), record, "GitHub refused: the link stays")
        FakeGitHub.answer = { _ in (204, "") }
        await h.coordinator.chrome.unpublishLink(token: { "test-token" })
        XCTAssertEqual(FakeGitHub.calls.map(\.method), ["DELETE", "DELETE"])
        XCTAssertEqual(h.text, "# Case\n")
    }
}

/// The note as an HTML page.
final class NotePageExportTests: XCTestCase {
    private func page(_ markdown: String, title: String = "Plan") -> String {
        RichText.page(markdown, title: title, palette: KoreTokensGen.palette(.light, .indigo)) { source in
            source == "a.png" ? "data:image/png;base64,AA==" : nil
        }
    }

    func testTheTitleIsAddedOnlyWhenTheBodyHasNone() {
        XCTAssertTrue(page("Words", title: "A & B").contains("<h1>A &amp; B</h1><p>Words</p>"))
        XCTAssertFalse(page("# Plan\n\nWords").contains("<h1>Plan</h1><h1>"))
        XCTAssertEqual(page("\n# Plan\n").components(separatedBy: "<h1>").count, 2)
    }

    func testPicturesTravelInsideThePage() {
        let html = page("![[a.png|300]] and ![A cat](a.png) and ![Lost](b.png)")
        XCTAssertTrue(html.contains("<img src=\"data:image/png;base64,AA==\" alt=\"\" width=\"300\"> and <img src=\"data:image/png;base64,AA==\" alt=\"A cat\"> and Lost"), html)
    }

    func testPicturesTravelSmallAndKeepTheirTransparency() throws {
        for (opaque, mime) in [(true, "image/jpeg"), (false, "image/png")] {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = opaque
            let picture = UIGraphicsImageRenderer(size: CGSize(width: 3000, height: 1500), format: format).pngData { context in
                UIColor.red.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 1500, height: 1500))
            }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
            try picture.write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            let uri = try XCTUnwrap(EditorImages.dataURI(file)), start = "data:\(mime);base64,"
            XCTAssertTrue(uri.hasPrefix(start), String(uri.prefix(40)))
            let shown = try XCTUnwrap(Data(base64Encoded: String(uri.dropFirst(start.count))).flatMap { UIImage(data: $0) })
            XCTAssertEqual(shown.size, CGSize(width: 2048, height: 1024))
        }
        XCTAssertNil(EditorImages.dataURI(URL(fileURLWithPath: "/nowhere.png")))
    }

    func testTablesRulesAndCallouts() {
        let html = page("| A | B |\n|---|:-:|\n| 1 | **2** |\n\n---\n\n> [!tip] Try it\n> Now")
        XCTAssertTrue(html.contains("<table><tr><th>A</th><th>B</th></tr><tr><td>1</td><td><b>2</b></td></tr></table>"), html)
        XCTAssertTrue(html.contains("<hr>"), html)
        XCTAssertTrue(html.contains("<blockquote><b>Try it</b></blockquote><blockquote>Now</blockquote>"), html)
    }

    func testTheNotesWordsCantBecomeMarkup() {
        let html = page("<script>x</script> [a](https://x.io/\"onclick=\"y)")
        XCTAssertFalse(html.contains("<script>"), html)
        XCTAssertFalse(html.contains("\"onclick"), html)
        // A picture inside a link's address: its tag must not land in the link's.
        let nested = page("[click](https://e.com/![a](https://x.y/ onfocus=alert`1` autofocus z))")
        XCTAssertFalse(nested.contains("onfocus"), nested)
        let picture = page("[click](https://e.com/![a](https://x.y/a.png))")
        XCTAssertTrue(picture.contains("<p><a href=\"https://e.com/a\">click</a></p>"), "the picture's words, never its tag: \(picture)")
        XCTAssertFalse(page("\u{FFFC}0\u{FFFC} ![a](https://x.y/a.png)").contains("<p><img"), "the note can't name a picture's place")
        // Only web, mail and in-page addresses are links; the rest is words.
        let links = page("[run](javascript:alert) [Run](JavaScript:alert) [data](data:text/html,x) [web](HTTPS://x.io) [mail](mailto:a@x.io) [up](#top)")
        XCTAssertTrue(links.contains("<p>run Run data <a href=\"HTTPS://x.io\">web</a> <a href=\"mailto:a@x.io\">mail</a> <a href=\"#top\">up</a></p>"), links)
    }

    func testTheFileName() {
        XCTAssertEqual(RichText.pageFileName("Q1/Q2: plan"), "Q1-Q2- plan.html")
        XCTAssertEqual(RichText.pageFileName(" "), "note.html")
    }
}

/// Who wrote each line, from Kore Cloud's kept texts.
final class LineAgentsTests: XCTestCase {
    private func kept(_ version: Int, _ author: String?, _ source: String?) -> CloudKeptVersion {
        CloudKeptVersion(id: version, path: "n.md", version: version, author: author, writtenAt: "", replacedAt: "", deleted: false, source: source)
    }
    private func live(_ version: Int, _ author: String?) -> CloudLiveVersion {
        CloudLiveVersion(version: version, author: author, device: nil, why: nil, writtenAt: "")
    }

    func testEachLineKeepsItsLastWriter() {
        let history = CloudNoteHistory(live: live(3, "Codex"), versions: [kept(2, "Claude", "a\nb\nc\n"), kept(1, nil, "a\n")])
        let found = LineAgents(history: history, agreed: (3, "a\nB\nc\n"))
        XCTAssertEqual(found.lines, ["a", "B", "c"])
        XCTAssertEqual(found.agents, [nil, "Codex", "Claude"])
        // Typed since, not yet in Kore Cloud: the owner's.
        XCTAssertEqual(found.carried(to: "new\na\nB\nc mine\n").agents, [nil, nil, "Codex", nil])
    }

    func testAWriterIsNeverGuessed() {
        // The oldest kept text is not the note's first: its lines have no known writer.
        XCTAssertEqual(LineAgents(history: CloudNoteHistory(live: nil, versions: [kept(7, "Claude", "a\n")]), agreed: nil).agents, [nil])
        // The note's first text is all its writer's.
        XCTAssertEqual(LineAgents(history: CloudNoteHistory(live: live(1, "Claude"), versions: []), agreed: (1, "a\n")).agents, ["Claude"])
        // This device is behind Kore Cloud: the newest writer is left out.
        let behind = CloudNoteHistory(live: live(3, "Claude"), versions: [kept(2, nil, "a\n"), kept(1, nil, "a\n")])
        XCTAssertEqual(LineAgents(history: behind, agreed: (2, "a\n")).carried(to: "a\nb\n").agents, [nil, nil])
        // A kept text that came without its words breaks the chain.
        let gap = CloudNoteHistory(live: nil, versions: [kept(3, "Claude", "a\nb\n"), kept(2, "Codex", nil), kept(1, nil, "a\n")])
        XCTAssertEqual(LineAgents(history: gap, agreed: nil).agents, [nil, nil])
    }

    func testWordsTheOwnerAlsoWroteNameNoOne() {
        let history = CloudNoteHistory(live: live(2, "Claude"), versions: [kept(1, nil, "- [ ] call\n")])
        XCTAssertEqual(LineAgents(history: history, agreed: (2, "- [ ] call\n- [ ] call\n\nmine\n")).byWords, ["mine": "Claude"])
    }

    @MainActor
    func testTheEditorTintsAnAgentsLineUntilItIsEdited() {
        let h = EditorHarness("one\ntwo|\nthree")
        defer { h.tearDown() }
        func tint(_ word: String) -> Any? {
            h.view.textStorage.attribute(.backgroundColor, at: (h.text as NSString).range(of: word).location, effectiveRange: nil)
        }
        let history = CloudNoteHistory(live: live(2, "Claude"), versions: [kept(1, nil, "one\nthree")])
        h.coordinator.chrome.lineAgents = LineAgents(history: history, agreed: (2, "one\ntwo\nthree"))
        // The lines are compared off the main thread.
        let deadline = Date().addingTimeInterval(2)
        while tint("two") == nil, Date() < deadline { EditorHarness.spin(0.01) }
        XCTAssertNil(tint("one"))
        XCTAssertNotNil(tint("two"))
        h.type("!")
        XCTAssertNil(tint("two"), "edited here: the owner's line now")
        // Its own save is nothing to ask Kore Cloud about; another writer's is.
        h.save()
        let asked = h.coordinator.chrome.outsideChanges
        h.diskChange(h.file)
        XCTAssertEqual(h.coordinator.chrome.outsideChanges, asked)
        h.diskChange(h.file + "\nfour")
        XCTAssertEqual(h.coordinator.chrome.outsideChanges, asked + 1)
        h.coordinator.chrome.lineAgents = nil
        XCTAssertNil(tint("two"))
    }
}
