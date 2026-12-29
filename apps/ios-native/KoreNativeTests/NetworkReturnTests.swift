import XCTest
@testable import Kore_Native

/// A link pasted while the network does not answer is read once it does
/// (seen 2026-12-22: DNS failed, and the post stayed a bare link for good).
/// The loader and the network's return are fakes.
@MainActor
final class NetworkReturnTests: XCTestCase {
    private let url = "https://x.com/ada/status/2001"
    private var head: String { XPostCard.head(url)! }

    /// Offline until `comeBack`, counting what it is asked.
    private final class Net {
        var up = false
        var asked = 0
        private var waiting: [CheckedContinuation<Bool, Never>] = []
        /// It was asked, failed, and its return is waited for.
        var isAwaited: Bool { !waiting.isEmpty }

        func read() throws -> SourceNote.Content? {
            asked += 1
            guard up else { throw URLError(.cannotFindHost) }
            return .init(body: .post(.init(name: "Ada", handle: "ada", avatar: nil, posted: nil, words: "Read at last.", images: [])), author: "@ada")
        }
        func wait() async -> Bool { await withCheckedContinuation { waiting.append($0) } }
        func comeBack() {
            up = true
            let all = waiting
            waiting = []
            all.forEach { $0.resume(returning: true) }
        }
    }

    private func editor(_ text: String, _ net: Net) -> (EditorHarness, PendingSourceNotes) {
        let h = EditorHarness(text)
        let pending = PendingSourceNotes(folder: h.root.appendingPathComponent("pending", isDirectory: true))
        h.coordinator.pendingPosts = pending
        h.coordinator.readPost = { _, _ in try await MainActor.run { try net.read() } }
        h.coordinator.waitForNetwork = { _ in await net.wait() }
        addTeardownBlock { @MainActor in
            net.comeBack()
            EditorHarness.spin(0.1)
            h.tearDown()
        }
        return (h, pending)
    }

    func testAPostPastedOfflineIsReadWhenTheNetworkReturns() {
        let net = Net()
        let (h, pending) = editor("- Should I?\n  - |\n- After", net)
        h.paste(url)
        EditorHarness.spin(0.3)
        XCTAssertEqual(h.text, "- Should I?\n  \(head)\n- After", "the link stands meanwhile")
        XCTAssertEqual(net.asked, 1, "and nothing asks again on its own")
        XCTAssertEqual(pending.items().count, 1)
        net.comeBack()
        EditorHarness.spin(0.3)
        XCTAssertTrue(h.text.contains("\n    > Read at last."), h.text)
        XCTAssertTrue(h.text.hasSuffix("\n- After"), h.text)
        XCTAssertTrue(pending.items().isEmpty)
    }

    func testAnEditedLineIsLeftAlone() {
        let net = Net()
        let (h, pending) = editor("|", net)
        h.paste(url)
        EditorHarness.spin(0.3)
        h.type(" my own words")
        let edited = h.text
        net.comeBack()
        EditorHarness.spin(0.3)
        XCTAssertEqual(h.text, edited)
        XCTAssertEqual(net.asked, 1, "not even asked for")
        XCTAssertTrue(pending.items().isEmpty)
    }

    func testANoteMadePrivateMeanwhileAsksNothing() {
        let net = Net()
        let (h, _) = editor("Words\n\n|", net)
        h.paste(url)
        EditorHarness.spin(0.3)
        h.view.edit(NSRange(location: 0, length: 0), "---\nprivate: true\n---\n")
        h.coordinator.textViewDidChange(h.view)
        let before = h.text
        net.comeBack()
        EditorHarness.spin(0.3)
        XCTAssertEqual(h.text, before)
        XCTAssertEqual(net.asked, 1)
    }

    /// Left before the network was back: the app writes the card in the file,
    /// as deep as the link stood, and never while the page is open or private.
    func testAPostLeftOfflineIsFilledIntoItsFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root.appendingPathComponent("vault", isDirectory: true))
        let pending = PendingSourceNotes(folder: root.appendingPathComponent("pending", isDirectory: true))
        let note = try XCTUnwrap(XPostCard.note(url))
        let path = try vault.createNote(titled: "Posts", in: "notes", text: "- Should I?\n  \(head)\n- After\n")
        try pending.add(.init(note: note, path: path, card: "  " + head))
        let net = Net()
        net.up = true
        func fill() async { await pending.fill(in: vault, read: { _, _ in try await MainActor.run { try net.read() } }, wrote: { _ in }) }

        // The title settles as the page closes: the file takes its name.
        let renamed = try vault.rename(path, to: "Reading list").path
        pending.moved(path, to: renamed)
        PendingSourceNotes.held.insert(note.id)
        await fill()
        PendingSourceNotes.held.remove(note.id)
        let open = try vault.read(renamed)
        try ("---\nprivate: true\n---\n" + open).write(to: vault.url(for: renamed), atomically: true, encoding: .utf8)
        await fill()
        XCTAssertEqual(net.asked, 0, "open, then private")

        try open.write(to: vault.url(for: renamed), atomically: true, encoding: .utf8)
        await fill()
        let filled = try vault.read(renamed)
        XCTAssertTrue(filled.contains("\n    > Read at last."), filled)
        XCTAssertTrue(filled.hasSuffix("\n- After\n"), filled)
        XCTAssertTrue(pending.items().isEmpty)
    }

    /// A link card asks again too, but only for what the network failed.
    func testAPreviewIsAskedForAgainWhenTheNetworkReturns() async throws {
        let net = Net(), file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        let previews = LinkPreviews(file: file, fetch: { url in
            if url.path == "/untitled" { return nil }
            _ = try await MainActor.run { try net.read() }
            return LinkPreview(kind: .page, title: "Page", site: "example.com", fetched: .now)
        }, wait: { _ in await net.wait() })
        let page = "https://example.com/page", untitled = "https://example.com/untitled"
        XCTAssertNil(previews.preview(page))
        XCTAssertNil(previews.preview(untitled))
        for _ in 0..<100 where !net.isAwaited { try await Task.sleep(for: .milliseconds(100)) }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(previews.preview(page))
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(net.asked, 1, "a redraw does not ask again")

        let redraw = expectation(forNotification: LinkPreviews.changed, object: nil) { $0.object as? String == page }
        net.comeBack()
        await fulfillment(of: [redraw], timeout: 2)
        XCTAssertFalse(previews.asked(page))
        XCTAssertTrue(previews.asked(untitled))
        XCTAssertNil(previews.preview(page))
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(previews.preview(page)?.title, "Page")
    }

    /// The real wait, on a connection that never went away: it holds, and lets go when cancelled.
    func testTheWaitHoldsWhileNothingChanges() async throws {
        var ended: Bool?
        let waiting = Task { @MainActor in ended = await NetworkReturn.wait() }
        try await Task.sleep(for: .seconds(1))
        XCTAssertNil(ended)
        waiting.cancel()
        await waiting.value
        XCTAssertEqual(ended, false)
    }

    func testOnlyTheNetworksFailuresAreTriedAgain() async throws {
        XCTAssertTrue(NetworkReturn.isNetwork(URLError(.cannotFindHost)))
        XCTAssertFalse(NetworkReturn.isNetwork(URLError(.badServerResponse)))
        let vault = Vault(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var tries: [Int] = [], asked = 0
        let answer = await XPostCard.reading(try XCTUnwrap(XPostCard.note(url)), keepingImagesIn: vault, read: { _, _ in
            asked += 1
            throw URLError(asked < 4 ? .cannotFindHost : .badServerResponse)
        }, wait: { tries.append($0); return $0 == 1 }, wanted: { true })
        XCTAssertEqual(answer, .refused)
        XCTAssertEqual(tries, [0, 1, 0], "the count starts over when the connection returns")
    }
}
