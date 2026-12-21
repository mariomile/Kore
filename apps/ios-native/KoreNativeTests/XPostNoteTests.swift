import XCTest
@testable import Kore_Native

/// The X type note, byte for byte as core writes it
/// (packages/core/src/x/post-note.test.ts and post-card.ts), and the share
/// sheet's X destination as the app writes it.
final class XPostNoteTests: XCTestCase {
    private let url = "https://x.com/karpathy/status/1894099637218545984"
    private var root = FileManager.default.temporaryDirectory
    private var vault: Vault { Vault(root: root.appendingPathComponent("vault", isDirectory: true)) }
    private var inbox: ShareInbox { ShareInbox(folder: root.appendingPathComponent("inbox", isDirectory: true)) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: vault.root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    // MARK: Title

    func testTitleIsTheAuthorAndTheFirstWordsCutAtAWord() {
        XCTAssertEqual(XPostNote.title(name: "Andrej Karpathy", handle: "karpathy",
                                       words: #"There's a new kind of coding I call "vibe coding", where you fully give in"#, day: "24 Feb 2025"),
                       "Andrej Karpathy, There's a new kind of coding I call vibe coding")
    }

    func testFirstWordsDropLinksMarkupAndUnsafeCharacters() {
        XCTAssertEqual(XPostNote.firstWords("**Big** [news](https://a.b) https://t.co/x: a/b #ship"), "Big news a b ship")
    }

    func testTitleFallsBackToTheDayThenTheHandle() {
        XCTAssertEqual(XPostNote.title(name: "", handle: "gdb", words: "https://t.co/abc", day: "6 Dec 2026"), "@gdb, 6 Dec 2026")
        XCTAssertEqual(XPostNote.dated("Greg, Hello", day: "6 Dec 2026"), "Greg, Hello (6 Dec 2026)")
        XCTAssertEqual(XPostNote.titles("T", day: nil, id: "9"), ["T", "T (9)"])
    }

    // MARK: Card

    func testCardIsTheOneTheShareSheetWrites() {
        let posted = ISO8601DateFormatter().date(from: "2025-02-24T18:00:00Z")
        let card = XPostNote.card(url: url, author: .init(name: "Andrej Karpathy", handle: "karpathy", posted: posted, avatar: "assets/x-avatar-karpathy.jpg"),
                                  words: "Line one\n\nLine two", images: ["assets/x-1894099637218545984-1.jpg"], note: "Worth trying")
        XCTAssertEqual(card, [
            "- ![|40](assets/x-avatar-karpathy.jpg) **Andrej Karpathy** [@karpathy](https://x.com/karpathy) [24 Feb 2025](\(url)) [[X posts]]",
            "",
            "  > Line one",
            "  >",
            "  > Line two",
            "  >",
            "  > ![](assets/x-1894099637218545984-1.jpg)",
            "",
            "  Worth trying",
        ].joined(separator: "\n"))
    }

    func testCardIsTheLinkAloneWhenThePostCouldNotBeRead() {
        XCTAssertEqual(XPostNote.card(url: url, author: nil, words: "", images: []), "- [@karpathy](\(url)) [[X posts]]")
    }

    func testCardDrawsTheQuotedPostAndTheVideoLink() {
        let card = XPostNote.card(url: url, author: .init(name: "A", handle: "a", posted: nil, avatar: nil), words: "Look", images: [], video: true,
                                  quoted: .init(url: "https://x.com/b/status/2", name: "B", handle: "b", words: "Original"))
        XCTAssertTrue(card.contains("  > [▶ Watch the video on X](\(url))"))
        XCTAssertTrue(card.contains("  > **B** [@b](https://x.com/b/status/2)\n  > Original"))
        XCTAssertTrue(card.contains("[Post on X]"))
    }

    // MARK: Note

    func testSourceTypesTheNoteXWithTheColumnsTheTypeShows() {
        let source = XPostNote.source(title: "Andrej Karpathy, Hi", card: "- card", url: url, name: "Andrej Karpathy", handle: "karpathy",
                                      published: "2025-02-24", collection: "AI", origin: .bookmark, captured: "2026-12-21", id: "01abc")
        XCTAssertEqual(source, """
        ---
        id: 01abc
        tags:
          - X
        url: \(url)
        author: Andrej Karpathy
        handle: "@karpathy"
        published: 2025-02-24
        raccolta: AI
        source: bookmark
        captured: 2026-12-21
        ---
        # Andrej Karpathy, Hi

        - card

        ## Le mie note

        """)
    }

    // MARK: Share sheet

    private let shared = URL(string: "https://x.com/karpathy/status/1894099637218545984?s=20")!
    private var post: SourceNote.Post {
        .init(name: "Andrej Karpathy", handle: "karpathy", avatar: nil, posted: ISO8601DateFormatter().date(from: "2025-02-24T18:00:00Z"),
              words: "There's a new kind of coding")
    }

    private func share(collection: String = "", thought: String = "") throws {
        try inbox.add(.init(content: .link(url: shared, title: "", selection: "", description: "", look: .card), place: .x(collection: collection), thought: thought))
    }

    private func drain(titles: Set<String> = [], read: @escaping (SourceNote, Vault) async throws -> SourceNote.Content?) async -> [String] {
        await XPostShare.drain(inbox, into: vault, titles: titles, read: read)
    }

    func testTheRegularDrainLeavesXPostsForTheApp() throws {
        try share()
        XCTAssertEqual(inbox.drain(into: vault, pending: nil), [])
        XCTAssertEqual(inbox.claim(where: \.isXPost).count, 1)
    }

    func testASharedPostBecomesANoteOfTheXTypeLinkedFromToday() async throws {
        try share(collection: "AI", thought: "Try it")
        let post = post
        let changed = await drain { _, _ in .init(body: .post(post)) }
        // The file is named as the vault names notes (NoteNaming); the title is the H1.
        let today = vault.todayPath()
        XCTAssertEqual(changed.count, 2)
        XCTAssertEqual(changed.last, today)
        let path = try XCTUnwrap(changed.first)
        XCTAssertTrue(path.hasPrefix("Input/X/"), path)
        XCTAssertTrue(try vault.read(path).contains("\n# Andrej Karpathy, There's a new kind of coding\n"))
        let text = try vault.read(path)
        XCTAssertTrue(text.contains("tags:\n  - X\n"))
        XCTAssertTrue(text.contains("url: https://x.com/karpathy/status/1894099637218545984\n"))
        XCTAssertTrue(text.contains("raccolta: AI\nsource: share\n"))
        XCTAssertTrue(text.contains("published: 2025-02-24\n"))
        XCTAssertTrue(text.hasSuffix("## Le mie note\n\nTry it\n"))
        XCTAssertEqual(try vault.read(today), "## [[Links]]\n\n- 𝕏 [[Andrej Karpathy, There's a new kind of coding]]\n")
        XCTAssertTrue(inbox.claim(where: \.isXPost).isEmpty)
    }

    func testAPostKeptAlreadyIsOnlyLinked() async throws {
        _ = try vault.save("---\nurl: https://x.com/karpathy/status/1894099637218545984\n---\n# Kept post\n\n- card\n", to: "Input/X/Kept post.md", base: "")
        try share(collection: "AI", thought: "Again")
        let changed = await drain { _, _ in XCTFail("a kept post is not read"); return nil }
        XCTAssertEqual(changed, ["Input/X/Kept post.md", vault.todayPath()])
        XCTAssertTrue(try vault.read("Input/X/Kept post.md").hasSuffix("Again\n"))
        XCTAssertTrue(try vault.read(vault.todayPath()).contains("- 𝕏 [[Kept post]]"))
        XCTAssertTrue(try vault.read("Input/X/Kept post.md").contains("\nraccolta: AI\n"), "the raccolta picked files the kept post")
        // A retry of a share already written leaves its thought there once.
        try share(thought: "Again")
        _ = await drain { _, _ in nil }
        XCTAssertEqual(try vault.read("Input/X/Kept post.md").components(separatedBy: "Again").count, 2)
    }

    func testAThoughtIsHeldOnlyAsAParagraphOfTheOwnSection() {
        let note = "# Kept, Try it now\n\n- Try it\n\n## Le mie note\n\nAgain\n"
        XCTAssertTrue(XPostShare.holds("Again", in: note))
        XCTAssertFalse(XPostShare.holds("Try it", in: note), "the card's words are not the thought")
        XCTAssertTrue(XPostShare.holds("One\n\nTwo", in: note + "\nOne\n\n\nTwo\n"), "a thought of several paragraphs")
    }

    func testANoteQuotingThePostDoesNotKeepIt() async throws {
        _ = try vault.save("---\nurl: https://x.com/someone/status/1\n---\n# Quoting\n\n> [@karpathy](https://x.com/karpathy/status/1894099637218545984)\n", to: "Input/X/Quoting.md", base: "")
        try share()
        let post = post
        let changed = await drain { _, _ in .init(body: .post(post)) }
        XCTAssertNotEqual(changed.first, "Input/X/Quoting.md")
        XCTAssertTrue(try vault.read(try XCTUnwrap(changed.first)).contains("\n# Andrej Karpathy, There's a new kind of coding\n"))
    }

    func testATitleTakenGetsThePostsDay() async throws {
        try share()
        let post = post
        let changed = await drain(titles: [TextRules.fold("Andrej Karpathy, There's a new kind of coding")]) { _, _ in .init(body: .post(post)) }
        XCTAssertTrue(try vault.read(try XCTUnwrap(changed.first)).contains("\n# Andrej Karpathy, There's a new kind of coding (24 Feb 2025)\n"))
        XCTAssertTrue(try vault.read(vault.todayPath()).contains("- 𝕏 [[Andrej Karpathy, There's a new kind of coding (24 Feb 2025)]]"))
    }

    func testOfflineWaitsThenWritesTheLinkAlone() async throws {
        struct Offline: Error {}
        try share()
        let none = await drain { _, _ in throw Offline() }
        XCTAssertEqual(none, [])
        XCTAssertEqual(inbox.claim(where: \.isXPost).count, 1, "the post waits for the network")
        let later = await XPostShare.drain(inbox, into: vault, titles: [], now: .now.addingTimeInterval(XPostShare.patience + 60)) { _, _ in throw Offline() }
        let path = try XCTUnwrap(later.first)
        XCTAssertTrue(try vault.read(vault.todayPath()).contains("- 𝕏 [[@karpathy]]"))
        XCTAssertTrue(try vault.read(path).contains("- [@karpathy](https://x.com/karpathy/status/1894099637218545984) [[X posts]]"))
    }

    func testCollectionsAreTheRaccolteMostUsedFirst() throws {
        for (name, raccolta) in [("a", "AI"), ("b", "Design"), ("c", "AI")] {
            _ = try vault.save("---\nraccolta: \(raccolta)\n---\n# \(name)\n", to: "Input/X/\(name).md", base: "")
        }
        XCTAssertEqual(XPostShare.collections(in: vault), ["AI", "Design"])
    }
}
