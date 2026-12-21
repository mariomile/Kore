import XCTest
@testable import Kore_Native

/// Pages the Chrome extension saves land as Tauri's capture-drain.ts writes
/// them: a capture note, its line under the day's Links, the spool gone.
final class CaptureInboxTests: XCTestCase {
    private var vault: Vault!
    private let id = "7c9e6679-7425-40de-944b-e07fc1f90ae7"

    override func setUpWithError() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-capture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent(CaptureInbox.folder), withIntermediateDirectories: true)
        vault = Vault(root: root)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: vault.root) }

    /// 12 June 2026, 15:30:22.845 on this Mac's clock, as the extension stamps it.
    private var capturedAt: (date: Date, text: String) {
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 12, hour: 15, minute: 30, second: 22, nanosecond: 845_000_000))!
        let format = ISO8601DateFormatter()
        format.timeZone = .current
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return (date, format.string(from: date))
    }

    private func spool(_ name: String, _ json: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: json)
        try data.write(to: vault.url(for: CaptureInbox.folder + "/" + name))
    }

    private func page(_ extra: [String: Any] = [:]) -> [String: Any] {
        ["version": 1, "id": id, "url": "https://example.com/post", "title": "Example [page]",
         "capturedAt": capturedAt.text, "source": "extension"].merging(extra) { _, new in new }
    }

    func testAPageBecomesACaptureNoteLinkedFromItsDay() throws {
        try spool("\(id).json", page(["selection": "  quoted words  "]))
        let outcome = CaptureInbox.drain(vault)
        XCTAssertEqual(outcome.drained, 1)
        XCTAssertNil(outcome.stopped)

        let base = "capture-2026-06-12-153022-845-7c9e"
        let daily = DailyLayout.load(root: vault.root).path(for: capturedAt.date)
        XCTAssertEqual(try vault.read(daily), "## [[Links]]\n\n- [[\(base)|Example page]]\n")
        let body = "# Example page\n\n- URL: https://example.com/post\n- Type: #capture\n\n## Selection\n\nquoted words\n"
        XCTAssertEqual(try vault.read("notes/\(base).md"), """
        ---
        aliases:
          - \(base)
        captureUrl: https://example.com/post
        capturedAt: \(capturedAt.text)
        captureSource: extension
        captureStatus: pending
        captureHash: \(PastedResources.hash(body))
        captureSelectionHash: \(PastedResources.hash("quoted words"))
        ---
        \(body)
        """)
        XCTAssertEqual(try vault.read("notes/links.md"), "# Links\n", "the Links note the section links is made once")
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.url(for: CaptureInbox.folder + "/\(id).json").path))
    }

    func testTheSamePageTheSameDayRefreshesItsNote() throws {
        try spool("\(id).json", page())
        _ = CaptureInbox.drain(vault)
        let again = "1f2e3d4c-0000-4000-8000-000000000000"
        try spool("\(again).json", page(["id": again, "title": "Renamed"]))
        let outcome = CaptureInbox.drain(vault)
        XCTAssertEqual(outcome.deduped, 1)
        let daily = try vault.read(DailyLayout.load(root: vault.root).path(for: capturedAt.date))
        XCTAssertEqual(daily, "## [[Links]]\n\n- [[capture-2026-06-12-153022-845-7c9e|Renamed]]\n", "one line, retitled")
    }

    func testAPageSavedAgainNeverWritesOverTheUsersWords() throws {
        try spool("\(id).json", page())
        _ = CaptureInbox.drain(vault)
        let path = "notes/capture-2026-06-12-153022-845-7c9e.md"
        let edited = try vault.read(path) + "\nMy own words.\n"
        try edited.write(to: vault.url(for: path), atomically: true, encoding: .utf8)
        try spool("\(id).json", page(["title": "Renamed"]))
        XCTAssertEqual(CaptureInbox.drain(vault).deduped, 1)
        XCTAssertEqual(try vault.read(path), edited)
    }

    func testAnAddressTellsItsKind() {
        XCTAssertEqual(LinkKind.tag(of: "https://example.com/Film.MP4?x=1"), "video")
        XCTAssertEqual(LinkKind.tag(of: "https://www.github.com/a/b"), "repo")
        XCTAssertNil(LinkKind.tag(of: "https://example.com/post"))
    }

    func testALineJoinsItsDayAsATaskAndANonEnvelopeIsKept() throws {
        let daily = DailyLayout.load(root: vault.root).path(for: capturedAt.date)
        try FileManager.default.createDirectory(at: vault.url(for: daily).deletingLastPathComponent(), withIntermediateDirectories: true)
        try "- note\n".write(to: vault.url(for: daily), atomically: true, encoding: .utf8)
        try spool("\(id).json", ["version": 1, "id": id, "kind": "task", "text": " call Anna ", "capturedAt": capturedAt.text, "source": "deep-link"])
        try spool("bad.json", ["version": 2])
        let outcome = CaptureInbox.drain(vault)
        XCTAssertEqual(outcome.invalid, 1)
        XCTAssertEqual(try vault.read(daily), "- note\n\n+ [ ] call Anna\n", "a task never joins a - list: it starts its own")
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.url(for: CaptureInbox.rejectedFolder + "/bad.json").path), "moved, never deleted")
    }

    func testTheHostIsRegisteredOnlyWithInstalledBrowsers() throws {
        let support = vault.root.appendingPathComponent("support", isDirectory: true)
        let chrome = support.appendingPathComponent("Google/Chrome/NativeMessagingHosts")
        try FileManager.default.createDirectory(at: chrome, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: chrome.appendingPathComponent("app.reflect.capture.json"))
        let host = vault.root.appendingPathComponent("kore-capture-host")
        try Data().write(to: host)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: host.path)

        try CaptureHost.register(vaultRoot: vault.root, support: support, host: host)

        let pointer = try JSONSerialization.jsonObject(with: Data(contentsOf: support.appendingPathComponent("kore/capture-pointer.json"))) as? [String: Any]
        XCTAssertEqual(pointer?["version"] as? Int, 1)
        XCTAssertEqual(pointer?["graphRoot"] as? String, vault.root.path)
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: chrome.appendingPathComponent("app.kore.capture.json"))) as? [String: Any]
        XCTAssertEqual(manifest?["path"] as? String, host.path)
        XCTAssertEqual(manifest?["allowed_origins"] as? [String], CaptureHost.extensionOrigins)
        XCTAssertFalse(FileManager.default.fileExists(atPath: chrome.appendingPathComponent("app.reflect.capture.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: support.appendingPathComponent("Vivaldi").path), "no manifest for a browser not installed")
    }

    func testABrowserClipCarriesThePageTextAndLandsOnce() throws {
        for _ in 0..<2 {
            try CaptureInbox.enqueue(url: "https://example.com/read", title: "Read me", contentText: "  What the page shows.  ",
                                     source: "in-app-browser", in: vault, now: capturedAt.date)
            XCTAssertNil(CaptureInbox.drain(vault).stopped)
        }
        let daily = try vault.read(DailyLayout.load(root: vault.root).path(for: capturedAt.date))
        XCTAssertEqual(daily.components(separatedBy: "|Read me]]").count, 2, "clipped twice, one line")
        let notes = try FileManager.default.contentsOfDirectory(atPath: vault.url(for: "notes").path).filter { CaptureNote.isCapture(String($0.dropLast(3))) }
        XCTAssertEqual(notes.count, 1)
        let note = try vault.read("notes/" + notes[0])
        XCTAssertTrue(note.contains("captureSource: in-app-browser"))
        XCTAssertTrue(note.contains("## Page Text\n\n\(CaptureNote.pageTextStart)\nWhat the page shows.\n\(CaptureNote.pageTextEnd)"))
    }
}
