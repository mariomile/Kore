import XCTest
@testable import Kore_Native

/// A link shared into a folder: the note's exact bytes, with and without its
/// content, against Tauri's capture-drain.test.ts.
final class SourceNoteTests: XCTestCase {
    /// Noon, so the local day is the same in every time zone near the Mac's.
    private let shared = Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 11, hour: 12)) ?? .now
    private let postURL = "https://x.com/karpathy/status/1886192184808149383"

    private func note(_ url: String, _ title: String, _ look: ShareLook, selection: String = "", thought: String = "") throws -> SourceNote {
        SourceNote(id: "01jxf0000000000000000000ab", url: try XCTUnwrap(URL(string: url)), title: title, look: look, selection: selection, thought: thought, captured: shared)
    }

    func testVideoKeepsItsTranscriptAndThePlainWatchLink() throws {
        let video = try note("https://m.youtube.com/watch?v=pW3wlkPoFZs&ra=m", "Claude Code + Obsidian", .embed)
        XCTAssertEqual(video.markdown(with: .init(body: .transcript("*Captions: English*\n\n[0:00] Hello"), author: "Some Channel")), """
        ---
        id: 01jxf0000000000000000000ab
        url: https://www.youtube.com/watch?v=pW3wlkPoFZs
        source: YouTube
        author: Some Channel
        captured: 2026-06-11
        ---
        # Claude Code + Obsidian

        ![](https://www.youtube.com/watch?v=pW3wlkPoFZs)

        ## Transcript

        *Captions: English*

        [0:00] Hello

        """)
    }

    func testArticleKeepsItsTextUnderPageText() throws {
        let article = try note("https://www.example.com/article", "Bitter lesson", .card, selection: "First line\n\nSecond line", thought: "For the ingest")
        XCTAssertEqual(article.markdown(with: .init(body: .article("The biggest lesson\u{2026}\n\nSecond paragraph."), author: "Rich Sutton", published: "2019-03-13T00:00:00Z")), """
        ---
        id: 01jxf0000000000000000000ab
        url: https://www.example.com/article
        source: example.com
        author: Rich Sutton
        published: 2019-03-13
        captured: 2026-06-11
        ---
        # Bitter lesson

        https://www.example.com/article

        > First line
        >
        > Second line

        For the ingest

        ## Page Text

        The biggest lesson\u{2026}

        Second paragraph.

        """)
    }

    func testOfflineKeepsTheLinkAlone() throws {
        XCTAssertEqual(try note("https://example.com/article", "Offline", .card).markdown(), """
        ---
        id: 01jxf0000000000000000000ab
        url: https://example.com/article
        source: example.com
        captured: 2026-06-11
        ---
        # Offline

        https://example.com/article

        """)
    }

    func testLooks() throws {
        let url = "https://example.com/Foo_(bar)"
        XCTAssertTrue(try note(url, "A [b]", .link).markdown().hasSuffix("\n\n[A \\[b\\]](https://example.com/Foo_%28bar%29)\n"))
        XCTAssertTrue(try note(url, "A", .large).markdown().hasSuffix("\n\n```embed\n\(url)\nlayout: large\n```\n"))
    }

    func testADateThatIsNotISOIsLeftOut() throws {
        XCTAssertFalse(try note("https://example.com/a", "A", .card).markdown(with: .init(body: .article("Text"), published: "March 13, 2019")).contains("published:"))
    }

    func testPostIsItsMarkdownCard() throws {
        let post = try note(postURL, "Karpathy post", .text, thought: "Worth a read")
        let posted = try Date("2026-02-02T23:30:00Z", strategy: .iso8601)
        let content = SourceNote.Content(body: .post(.init(
            name: "Andrej Karpathy", handle: "karpathy", avatar: "assets/x-avatar-karpathy.jpg", posted: posted,
            words: "Vibe coding, see [this](https://example.com/vibe).\nSecond line", images: ["assets/x-1886192184808149383-1.jpg"]
        )), author: "@karpathy")
        XCTAssertEqual(post.markdown(with: content), """
        ---
        id: 01jxf0000000000000000000ab
        url: \(postURL)
        source: X
        author: "@karpathy"
        captured: 2026-06-11
        ---
        # Karpathy post

        - ![|40](assets/x-avatar-karpathy.jpg) **Andrej Karpathy** [@karpathy](https://x.com/karpathy) [2 Feb 2026](\(postURL)) [[X posts]]

          > Vibe coding, see [this](https://example.com/vibe).
          > Second line
          >
          > ![](assets/x-1886192184808149383-1.jpg)

          Worth a read

        """)
    }

    func testPostOffline() throws {
        XCTAssertTrue(try note(postURL, "Karpathy post", .text).markdown()
            .hasSuffix("author: \"@karpathy\"\ncaptured: 2026-06-11\n---\n# Karpathy post\n\n- [@karpathy](\(postURL)) [[X posts]]\n"))
    }

    // MARK: Title and link

    func testYouTubeTitlesDropTheSite() throws {
        let video = try XCTUnwrap(URL(string: "https://youtu.be/pW3wlkPoFZs?si=x")), page = try XCTUnwrap(URL(string: "https://example.com"))
        XCTAssertEqual(SourceNote.title("Claude Code +\n Obsidian - YouTube", of: video), "Claude Code + Obsidian")
        XCTAssertEqual(SourceNote.title("How to - YouTube", of: page), "How to - YouTube")
    }

    func testVideoLinksAreTheWatchLink() throws {
        for url in ["https://youtu.be/pW3wlkPoFZs?si=abc", "https://www.youtube.com/shorts/pW3wlkPoFZs", "https://www.youtube.com/watch?t=3&v=pW3wlkPoFZs"] {
            XCTAssertEqual(try note(url, "A", .embed).address, "https://www.youtube.com/watch?v=pW3wlkPoFZs")
        }
        XCTAssertEqual(try note("https://example.com/a?b=c", "A", .card).address, "https://example.com/a?b=c")
    }

    /// What the sheet calls a video or a post is what its note reads.
    func testKindsFollowTheLink() throws {
        func kind(_ link: String) throws -> ShareLook.Kind { .of(try XCTUnwrap(URL(string: link))) }
        XCTAssertEqual(try kind("https://youtu.be/dQw4w9WgXcQ"), .video)
        XCTAssertEqual(try kind("https://www.youtube.com/@channel"), .page)
        XCTAssertEqual(try kind("https://x.com/i/web/status/123"), .post)
        XCTAssertEqual(try kind("https://x.com/someone"), .page)
    }

    func testTodaysLink() {
        XCTAssertEqual(SourceNote.wikiLink(to: "Input/bitter-lesson.md", title: "Bitter | lesson [1]"), "[[bitter-lesson|Bitter lesson 1]]")
        XCTAssertEqual(SourceNote.wikiLink(to: "Input/Bitter lesson.md", title: "Bitter lesson"), "[[Bitter lesson]]")
    }

    func testNewIDIsAULID() {
        let id = SourceNote.newID(at: Date(timeIntervalSince1970: 1_469_918_176.385))
        XCTAssertTrue(id.hasPrefix("01aryz6s41"))
        XCTAssertNotNil(id.wholeMatch(of: /[0-9a-hjkmnp-tv-z]{26}/))
    }

    func testLooksInAFolder() throws {
        let suite = "SourceNoteTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(ShareLook.Kind.page.looks(quoting: true, inFolder: true).contains(.text))
        XCTAssertTrue(ShareLook.Kind.page.looks(quoting: true, inFolder: false).contains(.text))
        defaults.set("text", forKey: "share.look.page")
        XCTAssertEqual(ShareLook.remembered(for: .page, quoting: true, inFolder: true, defaults: defaults), .card, "a remembered Text is the card in a folder")
        XCTAssertEqual(ShareLook.remembered(for: .page, quoting: true, inFolder: false, defaults: defaults), .text)
        XCTAssertEqual(ShareLook.remembered(for: .post, quoting: false, inFolder: true, defaults: defaults), .text, "a post in a folder starts as its card")
        XCTAssertEqual(ShareLook.remembered(for: .post, quoting: false, inFolder: false, defaults: defaults), .text, "and in today's note, as in Tauri")
        defaults.set("embed", forKey: "share.look.post")
        XCTAssertEqual(ShareLook.remembered(for: .post, quoting: false, inFolder: false, defaults: defaults), .text, "an old remembered Embed is not kept")
    }

    // MARK: Filled by the app

    private func place() throws -> (vault: Vault, pending: PendingSourceNotes) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return (Vault(root: root.appendingPathComponent("vault", isDirectory: true)), PendingSourceNotes(folder: root.appendingPathComponent("pending", isDirectory: true)))
    }

    func testTheAppWritesTheContentOnceOverWhatWasEdited() async throws {
        let (vault, pending) = try place()
        var waiting = try note("https://example.com/article", "Bitter lesson", .card)
        waiting.captured = .now
        let path = try vault.createNote(titled: waiting.title, in: "Input/Clippings", text: waiting.markdown())
        XCTAssertEqual(path, "Input/Clippings/bitter-lesson.md")
        try pending.add(.init(note: waiting, path: path))
        // Edited before the app read the page.
        let edited = try vault.read(path).replacingOccurrences(of: "# Bitter lesson", with: "# The bitter lesson")
        try edited.write(to: vault.url(for: path), atomically: true, encoding: .utf8)

        await pending.fill(in: vault, read: { _, _ in throw URLError(.notConnectedToInternet) }, wrote: { _ in })
        XCTAssertEqual(try vault.read(path), edited, "offline nothing changes")
        XCTAssertEqual(pending.items().count, 1, "and it is tried again")

        var wrote: [String] = []
        await pending.fill(in: vault, read: { _, _ in .init(body: .article("All of it."), author: "Rich Sutton") }, wrote: { wrote.append($0) })
        let filled = try vault.read(path)
        XCTAssertTrue(filled.contains("# The bitter lesson\n"))
        XCTAssertTrue(filled.contains("source: example.com\nauthor: Rich Sutton\ncaptured: "))
        XCTAssertTrue(filled.hasSuffix("\n\n## Page Text\n\nAll of it.\n"))
        XCTAssertEqual(wrote, [path])
        XCTAssertTrue(pending.items().isEmpty)
    }

    /// An X post shared to today's note is its whole card there once the app
    /// has read it, as Tauri writes it (Mario, 2026-12-17: only a cut card).
    func testAPostInTodaysNoteGetsItsWholeCard() async throws {
        let (vault, pending) = try place()
        var post = try note(postURL, "Karpathy post", .text)
        post.captured = .now
        let card = post.card(with: nil)
        XCTAssertEqual(card, "- [@karpathy](\(postURL)) [[X posts]]", "the link alone until it is read")
        let today = "daily/2026-12-17.md"
        try FileManager.default.createDirectory(at: vault.url(for: today).deletingLastPathComponent(), withIntermediateDirectories: true)
        try "# Today\n\n## [[Links]]\n\(card)\n".write(to: vault.url(for: today), atomically: true, encoding: .utf8)
        // The same post shared again with a thought: its own card, left for its own item.
        try "# Today\n\n## [[Links]]\n\(card)\n\(card)\n\n  Read later\n".write(to: vault.url(for: today), atomically: true, encoding: .utf8)
        try pending.add(.init(note: post, path: today, card: card))
        let words = String(repeating: "Long post words. ", count: 40)
        await pending.fill(in: vault, read: { _, _ in .init(body: .post(.init(name: "Andrej Karpathy", handle: "karpathy", avatar: nil, posted: nil, words: words, images: [])), author: "@karpathy") }, wrote: { _ in })
        let filled = try vault.read(today)
        XCTAssertTrue(filled.hasPrefix("# Today\n\n## [[Links]]\n- **Andrej Karpathy** [@karpathy](https://x.com/karpathy)"), filled)
        XCTAssertTrue(filled.contains("  > " + words.trimmingCharacters(in: .whitespaces)), "the whole text")
        XCTAssertTrue(filled.hasSuffix("\n\(card)\n\n  Read later\n"), "the other share is untouched: \(filled)")
        XCTAssertTrue(pending.items().isEmpty)
    }

    func testAnotherVaultsNoteWaitsAndAnOldOneIsForgotten() async throws {
        let (vault, pending) = try place()
        var waiting = try note("https://example.com/a", "A", .card)
        waiting.captured = .now
        try pending.add(.init(note: waiting, path: "Input/a.md"))
        await pending.fill(in: vault, read: { _, _ in XCTFail("not this vault's"); return nil }, wrote: { _ in })
        XCTAssertEqual(pending.items().count, 1)
        XCTAssertTrue(pending.items(now: .now + PendingSourceNotes.maxAge + 60).isEmpty)
        XCTAssertTrue(pending.items().isEmpty, "gone from disk too")
    }

    func testKeptPicturesAreStoredOnce() throws {
        let (vault, _) = try place()
        XCTAssertEqual(try vault.keepAsset(Data("a".utf8), named: "x-avatar-karpathy.jpg"), "assets/x-avatar-karpathy.jpg")
        XCTAssertEqual(try vault.keepAsset(Data("a".utf8), named: "x-avatar-karpathy.jpg"), "assets/x-avatar-karpathy.jpg")
        XCTAssertEqual(try vault.keepAsset(Data("b".utf8), named: "x-avatar-karpathy.jpg"), "assets/x-avatar-karpathy-2.jpg")
    }

    /// An evicted file is only a `.name.icloud` placeholder here, and still taken.
    func testANoteOrPictureInICloudOnlyIsNotWrittenOver() throws {
        let (vault, _) = try place()
        let folder = vault.url(for: "Input")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent(".me-at-the-zoo.md.icloud"))
        XCTAssertEqual(try vault.createNote(titled: "Me at the zoo", in: "Input", text: "# Me at the zoo\n"), "Input/me-at-the-zoo-2.md")
        try Data().write(to: folder.appendingPathComponent(".Idea.md.icloud"))
        XCTAssertEqual(try vault.createNote(named: "Idea", in: "Input"), "Input/Idea 2.md")
        let assets = vault.url(for: vault.attachmentFolder)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try Data().write(to: assets.appendingPathComponent(".x-avatar-a.jpg.icloud"))
        XCTAssertEqual(try vault.keepAsset(Data("a".utf8), named: "x-avatar-a.jpg"), vault.attachmentFolder + "/x-avatar-a-2.jpg")
    }
}
