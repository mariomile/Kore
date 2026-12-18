import XCTest
@testable import Kore_Native

/// What the share sheet saves, as it lands in the vault: the bytes Tauri
/// writes for the same share (placed-capture.ts, file-capture.ts).
final class ShareInboxTests: XCTestCase {
    private var root = FileManager.default.temporaryDirectory
    private var vault: Vault { Vault(root: root.appendingPathComponent("vault", isDirectory: true)) }
    private var inbox: ShareInbox { ShareInbox(folder: root.appendingPathComponent("inbox", isDirectory: true)) }
    private var pending: PendingSourceNotes { PendingSourceNotes(folder: root.appendingPathComponent("pending", isDirectory: true)) }
    private var today: String { vault.todayPath() }
    private let page = URL(string: "https://example.com/a")!
    private let post = URL(string: "https://x.com/karpathy/status/1886192184808149383")!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: vault.root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func link(_ url: URL, _ title: String = "A page", look: ShareLook = .card, selection: String = "", description: String = "") -> ShareInbox.Item.Content {
        .link(url: url, title: title, selection: selection, description: description, look: look)
    }

    @discardableResult
    private func share(_ content: ShareInbox.Item.Content, to place: ShareInbox.Item.Place = .today, thought: String = "", files: [URL] = []) throws -> [String] {
        try inbox.add(.init(content: content, place: place, thought: thought), files: files)
        return inbox.drain(into: vault, pending: pending)
    }

    private func write(_ text: String, to path: String) throws { _ = try vault.save(text, to: path, base: "") }

    private func file(_ name: String, _ bytes: String = "bytes") throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data(bytes.utf8).write(to: url)
        return url
    }

    func testALinkGoesUnderLinksInToday() throws {
        XCTAssertEqual(try share(link(page), thought: "Why"), [today])
        XCTAssertEqual(try vault.read(today), "## [[Links]]\n\nhttps://example.com/a\n\nWhy\n")
        let other = try XCTUnwrap(URL(string: "https://example.com/b"))
        try share(link(other, "B [1]", look: .link))
        XCTAssertEqual(try vault.read(today), "## [[Links]]\n\nhttps://example.com/a\n\nWhy\n\n[B 1](https://example.com/b)\n")
    }

    func testTheSectionEndsAtTheNextHeadingAndAPlainOneBecomesTheLink() throws {
        try write("# Today\n\n## Links\n\nold\n\n### Inside\n\nmore\n\n## Later\n\nrest\n", to: today)
        try share(link(page))
        XCTAssertEqual(try vault.read(today), "# Today\n\n## [[Links]]\n\nold\n\n### Inside\n\nmore\n\nhttps://example.com/a\n\n## Later\n\nrest\n")
    }

    func testAHeadingInCodeIsCode() throws {
        try write("```\n## Links\n```\n", to: today)
        try share(link(page))
        XCTAssertEqual(try vault.read(today), "```\n## Links\n```\n\n## [[Links]]\n\nhttps://example.com/a\n")
    }

    /// The list is there after one opening, also for a vault with days alone.
    func testTheAppPublishesTheNotesTheSheetOffers() throws {
        try write("# One\n", to: "Work/one.md")
        _ = vault.listNotes()
        ShareTargetList.publish(from: vault, to: root)
        let file = root.appendingPathComponent(ShareTargetsFile.name)
        XCTAssertEqual(try JSONDecoder().decode(ShareTargetList.self, from: Data(contentsOf: file)).notes.map(\.path), ["Work/one.md"])
        try FileManager.default.removeItem(at: file)
        let days = Vault(root: root.appendingPathComponent("days", isDirectory: true))
        _ = try days.save("- a\n", to: days.todayPath(), base: "")
        _ = days.listNotes()
        ShareTargetList.publish(from: days, to: root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    /// A vault made before the App Group opens where it is, beside newer ones.
    func testAVaultInDocumentsIsFoundAndStaysThere() throws {
        let fm = FileManager.default
        let group = root.appendingPathComponent("group"), documents = root.appendingPathComponent("documents")
        for folder in ["documents/Vaults/Kore", "documents/Vaults/Both", "group/Vaults/Both", "group/Vaults/New"] {
            try fm.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        XCTAssertEqual(VaultLibrary.deviceVaults(base: group, documents: documents).map(\.name), ["Both", "Kore", "New"])
        func place(_ folder: String) -> String { VaultLibrary.deviceRoot(folder, base: group, documents: documents).path }
        XCTAssertEqual(place("Vaults/Kore"), documents.appendingPathComponent("Vaults/Kore").path)
        XCTAssertEqual(place("Vaults/Both"), documents.appendingPathComponent("Vaults/Both").path, "never hidden by an older copy")
        XCTAssertEqual(place("Vaults/New"), group.appendingPathComponent("Vaults/New").path)
        XCTAssertEqual(place("Vaults/Fresh"), group.appendingPathComponent("Vaults/Fresh").path, "a new one goes to the shared storage")
    }

    func testTheSameLinkTwiceIsOne() throws {
        try share(link(page))
        XCTAssertEqual(try share(link(page)), [], "nothing changed")
        XCTAssertEqual(try vault.read(today), "## [[Links]]\n\nhttps://example.com/a\n")
    }

    func testALinkGoesAtTheEndOfTheNotePicked() throws {
        try write("# Reading\n\nText\n\n\n", to: "notes/reading.md")
        XCTAssertEqual(try share(link(page), to: .note("notes/reading.md")), ["notes/reading.md"])
        XCTAssertEqual(try vault.read("notes/reading.md"), "# Reading\n\nText\n\nhttps://example.com/a\n")
        XCTAssertEqual(try share(link(page), to: .note("notes/gone.md")), [today], "a note that is gone: today")
    }

    func testALinkAsANoteInAnyFolder() throws {
        let changed = try share(link(page, look: .large), to: .new(title: "Bitter [lesson]", folder: "Input/Deep/Er"), thought: "Why")
        XCTAssertEqual(changed, ["Input/Deep/Er/bitter-lesson.md", today])
        let text = try vault.read(changed[0])
        XCTAssertTrue(text.contains("\nurl: https://example.com/a\nsource: example.com\n"), text)
        XCTAssertTrue(text.hasSuffix("# Bitter lesson\n\n```embed\nhttps://example.com/a\nlayout: large\n```\n\nWhy\n"), text)
        XCTAssertEqual(try vault.read(today), "## [[Links]]\n\n[[bitter-lesson|Bitter lesson]]\n")
        XCTAssertEqual(pending.items().map(\.path), [changed[0]], "its whole text comes when the app reads it")
    }

    func testAPostWaitsForItsCardAndAPageForItsText() async throws {
        try share(link(post, look: .text))
        XCTAssertEqual(try vault.read(today), "## [[Links]]\n\n- [@karpathy](\(post.absoluteString)) [[X posts]]\n")
        try write("# Reading\n", to: "reading.md")
        try share(link(page, look: .text, description: "About it"), to: .note("reading.md"), thought: "Why")
        XCTAssertEqual(try vault.read("reading.md"), "# Reading\n\nhttps://example.com/a\n\n> About it\n\nWhy\n")
        await pending.fill(in: vault, read: { note, _ in
            note.url.host() == "example.com" ? .init(body: .article("One.\n\nTwo."))
                : .init(body: .post(.init(name: "Andrej", handle: "karpathy", avatar: nil, posted: nil, words: "Words", images: [])))
        }, wrote: { _ in })
        XCTAssertEqual(try vault.read("reading.md"), "# Reading\n\nhttps://example.com/a\n\n> One.\n>\n> Two.\n\nWhy\n")
        XCTAssertTrue(try vault.read(today).hasSuffix("[[X posts]]\n\n  > Words\n"))
        XCTAssertTrue(pending.items().isEmpty)
    }

    func testFilesGoInTheDaysBodyAboveLinks() throws {
        try write("Morning\n\n## [[Links]]\n\nhttps://example.com/b\n", to: today)
        try share(.files(["IMG 1 (2).JPG", "Q3 Report [final].pdf"]), thought: "Both", files: [try file("a.jpg"), try file("b.pdf")])
        XCTAssertEqual(try vault.read(today), "Morning\n\n![](assets/img-1-2.jpg)\n\n[Q3 Report \\[final\\].pdf](assets/q3-report-final.pdf)\n\nBoth\n\n## [[Links]]\n\nhttps://example.com/b\n")
        XCTAssertEqual(try String(contentsOf: vault.url(for: "assets/q3-report-final.pdf"), encoding: .utf8), "bytes")
    }

    func testAPhotoAsANoteOfItsOwn() throws {
        let changed = try share(.files(["Sunset.png"]), to: .new(title: "", folder: ""), files: [try file("a.png")])
        XCTAssertEqual(changed, ["shared-files.md", today])
        XCTAssertTrue(try vault.read(changed[0]).hasSuffix("---\n# Shared files\n\n![](assets/sunset.png)\n"))
        XCTAssertEqual(try vault.read(today), "[[shared-files|Shared files]]\n")
    }

    func testTheListTheSheetOffers() {
        func note(_ path: String, _ title: String) -> NoteSummary {
            NoteSummary(path: path, title: title, preview: "", modified: Date(timeIntervalSince1970: 2), folder: "")
        }
        let list = ShareTargetList(notes: [note("A/B/one.md", "One"), note("A/two.md", "Two"), note("three.md", "Three")], newNoteFolder: "notes")
        XCTAssertEqual(list.notes.map(\.path), ["A/B/one.md", "A/two.md", "three.md"])
        XCTAssertEqual(list.notes.first, .init(path: "A/B/one.md", title: "One", mtime: 2000))
        XCTAssertEqual(list.folders, [.init(path: "A", count: 2), .init(path: "A/B", count: 1)])
        XCTAssertEqual(list.newNoteFolder, "notes")
    }

    func testTextJoinsTheListTheDayEndsWith() throws {
        try share(.text("First\n\nsecond line"))
        XCTAssertEqual(try vault.read(today), "- First second line\n")
        try write("# Day\n\n* one\n  * under\n\n", to: "x.md")
        XCTAssertEqual(NoteBlocks.appending(item: "two", to: try vault.read("x.md")), "# Day\n\n* one\n  * under\n* two\n")
        XCTAssertEqual(NoteBlocks.appending(item: "two", to: "- one\n\nProse\n"), "- one\n\nProse\n\n- two\n")
    }

    /// A note that cannot be read now is never written over, nor the share lost.
    func testAShareWaitsForANoteItCannotRead() throws {
        let folder = vault.url(for: today).deletingLastPathComponent(), name = vault.url(for: today).lastPathComponent
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let placeholder = folder.appendingPathComponent(".\(name).icloud")
        try Data().write(to: placeholder)
        XCTAssertEqual(try share(link(page)), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.url(for: today).path))
        try FileManager.default.removeItem(at: placeholder)
        XCTAssertEqual(inbox.drain(into: vault, pending: pending), [today], "written once it is back")
        XCTAssertEqual(inbox.drain(into: vault, pending: pending), [], "once")
    }

    func testAShareTheSheetWasStoppedOnIsTakenUpLater() throws {
        let item = ShareInbox.Item(content: .text("Kept"))
        try inbox.add(item)
        let ready = inbox.folder.appendingPathComponent(item.id), taken = ready.appendingPathExtension("taken")
        try FileManager.default.moveItem(at: ready, to: taken)
        XCTAssertEqual(inbox.drain(into: vault, pending: pending), [], "someone is writing it")
        XCTAssertEqual(inbox.drain(into: vault, pending: pending, now: .now + 600), [today])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: inbox.folder.path), [])
    }

    func testANoteTheSheetWroteLeadsTheListAndCountsInItsFolders() throws {
        let list = try JSONSerialization.data(withJSONObject: [
            "version": 1, "newNoteFolder": "notes",
            "notes": [["path": "Inbox/old.md", "title": "Old", "mtime": 1.0]],
            "folders": [["path": "Inbox", "count": 1]],
        ] as [String: Any])
        let data = try XCTUnwrap(ShareTargetsFile.adding([(path: "Input/Articles/new.md", title: "New"), (path: "Inbox/old.md", title: "Old")], to: list, now: Date(timeIntervalSince1970: 2)))
        let read = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((read["notes"] as? [[String: Any]])?.compactMap { $0["path"] as? String }, ["Input/Articles/new.md", "Inbox/old.md"])
        let counts = Dictionary(uniqueKeysWithValues: (read["folders"] as? [[String: Any]] ?? []).map { ($0["path"] as! String, $0["count"] as! Int) })
        XCTAssertEqual(counts, ["Inbox": 1, "Input": 1, "Input/Articles": 1])
        XCTAssertEqual(read["newNoteFolder"] as? String, "notes")
        XCTAssertNil(ShareTargetsFile.adding([], to: Data("{\"version\":2}".utf8), now: .now))
    }
}
