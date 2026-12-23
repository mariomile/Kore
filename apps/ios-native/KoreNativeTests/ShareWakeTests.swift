import XCTest
@testable import Kore_Native

/// What finishes a share with nobody opening Kore: whom the sheet's wake asks,
/// and the pass that takes what was shared.
final class ShareWakeTests: XCTestCase {
    private var root = FileManager.default.temporaryDirectory
    private let page = URL(string: "https://example.com/a")!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("vault"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func link(_ url: URL) -> ShareInbox.Item.Content { .link(url: url, title: "A page", selection: "", description: "", look: .text) }

    func testTheWakeAsksKoreCloudElseTheLinkItselfElseNobody() {
        let cloud = "https://kore.example.workers.dev"
        for content in [link(page), .text("Remember the milk"), .files(["Sunset.jpg"])] {
            XCTAssertEqual(ShareWake.request(for: .init(content: content), cloud: cloud)?.url?.absoluteString, "https://kore.example.workers.dev/info?wait=6")
        }
        XCTAssertEqual(ShareWake.request(for: .init(content: link(page)), cloud: nil)?.url, page)
        // A card in today's note is whole already: its site is not asked.
        let card = ShareInbox.Item.Content.link(url: page, title: "A page", selection: "", description: "", look: .card)
        XCTAssertNil(ShareWake.request(for: .init(content: card), cloud: nil))
        XCTAssertEqual(ShareWake.request(for: .init(content: card, place: .new(title: "A page", folder: "")), cloud: nil)?.url, page)
        XCTAssertNil(ShareWake.request(for: .init(content: .text("Remember the milk")), cloud: nil))
        XCTAssertNil(ShareWake.request(for: .init(content: .files(["Sunset.jpg"])), cloud: nil))
    }

    func testAnotherBackgroundSessionIsNotAShare() {
        XCTAssertFalse(ShareWake.received("com.example.other"))
    }

    /// Kore opens while a wake's pass is reading: the share that landed in
    /// between is taken too, and nothing is read twice.
    @MainActor
    func testAShareThatLandsDuringAPassIsTakenByTheNext() async throws {
        let vault = Vault(root: root.appendingPathComponent("vault", isDirectory: true))
        let inbox = ShareInbox(folder: root.appendingPathComponent("inbox", isDirectory: true))
        let pending = PendingSourceNotes(folder: root.appendingPathComponent("pending", isDirectory: true))
        let second = try XCTUnwrap(URL(string: "https://example.com/b"))
        let asked = Asked()
        let started = expectation(description: "the first page is being read")
        @Sendable func read(_ note: SourceNote, _ vault: Vault) async throws -> SourceNote.Content? {
            if await asked.add(note.url) == 1 {
                started.fulfill()
                try await Task.sleep(for: .milliseconds(300))
            }
            return .init(body: .article("All of \(note.url.lastPathComponent)."), author: nil)
        }

        try inbox.add(.init(content: link(page), place: .new(title: "First", folder: "Notes")))
        let first = Task { await ShareArrivals.take(into: vault, inbox: inbox, pending: pending, read: read) }
        await fulfillment(of: [started], timeout: 5)
        try inbox.add(.init(content: link(second), place: .new(title: "Second", folder: "Notes")))
        await ShareArrivals.take(into: vault, inbox: inbox, pending: pending, read: read)
        await first.value

        XCTAssertTrue(try vault.read("Notes/first.md").contains("All of a."))
        XCTAssertTrue(try vault.read("Notes/second.md").contains("All of b."))
        let urls = await asked.urls
        XCTAssertEqual(urls, [page, second])
    }

    /// A wake has a few seconds: the first page never answers in them.
    @MainActor
    func testASlowPageHoldsNoOtherShareBack() async throws {
        let vault = Vault(root: root.appendingPathComponent("vault", isDirectory: true))
        let inbox = ShareInbox(folder: root.appendingPathComponent("inbox", isDirectory: true))
        let pending = PendingSourceNotes(folder: root.appendingPathComponent("pending", isDirectory: true))
        let second = try XCTUnwrap(URL(string: "https://example.com/b"))
        let slow = page
        try inbox.add(.init(content: link(slow), place: .new(title: "First", folder: "Notes")))
        try inbox.add(.init(content: link(second), place: .new(title: "Second", folder: "Notes")))

        let finished = await BackgroundSync.run(limit: .seconds(2)) {
            await ShareArrivals.take(into: vault, inbox: inbox, pending: pending) { note, _ in
                if note.url == slow { try await Task.sleep(for: .seconds(60)) }
                return .init(body: .article("All of \(note.url.lastPathComponent)."), author: nil)
            }
            return true
        }

        XCTAssertFalse(finished)
        XCTAssertTrue(try vault.read("Notes/second.md").contains("All of b."))
        XCTAssertTrue(try vault.read("Notes/first.md").contains(slow.absoluteString), "its link is there")
        XCTAssertEqual(pending.items().map(\.note.url), [slow], "and the page is read the next time")
    }
}

private actor Asked {
    private(set) var urls: [URL] = []

    /// How many were asked for, this one included.
    func add(_ url: URL) -> Int {
        urls.append(url)
        return urls.count
    }
}
