import XCTest
@testable import Kore_Native

/// A drained capture is filled in as Tauri's capture-enrichment.ts fills it:
/// the page's tags, then the default provider, never over the user's edits.
final class CaptureEnrichmentTests: XCTestCase {
    private var vault: Vault!
    private let id = "7c9e6679-7425-40de-944b-e07fc1f90ae7"
    private let base = "capture-2026-06-12-153022-845-7c9e"
    private var daily: String!

    override func setUpWithError() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-enrich-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent(CaptureInbox.folder), withIntermediateDirectories: true)
        vault = Vault(root: root)
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 12, hour: 15, minute: 30, second: 22, nanosecond: 845_000_000))!
        daily = DailyLayout.load(root: root).path(for: date)
        let format = ISO8601DateFormatter()
        format.timeZone = .current
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        // A page the extension saved with no title: the note shows its host.
        let json: [String: Any] = ["version": 1, "id": id, "url": "https://example.com/post", "title": "",
                                   "capturedAt": format.string(from: date), "source": "extension"]
        try JSONSerialization.data(withJSONObject: json).write(to: vault.url(for: CaptureInbox.folder + "/\(id).json"))
        XCTAssertEqual(CaptureInbox.drain(vault).drained, 1)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: vault.root) }

    private func sources(provider: AIProviderConfig? = nil, reply: String = "") -> CaptureEnrichment.Sources {
        CaptureEnrichment.Sources(
            scrape: { _ in .page(.init(title: "Example post - Example", description: "What the page\nsays.", siteName: "Example")) },
            image: { _ in nil },
            provider: provider,
            hasCredential: { _ in true },
            complete: { _, _, _ in reply }
        )
    }

    private var note: String { (try? vault.read("notes/\(base).md")) ?? "" }
    private func key(_ name: String) -> String? { NoteText.frontmatterValues(note).first { $0.key == name }?.value.text }

    func testThePagesTagsTitleAndDescribeTheCapture() async throws {
        let outcome = await CaptureEnrichment.run(vault, sources: sources())
        XCTAssertEqual(outcome.enriched, 1)
        XCTAssertTrue(note.hasSuffix("# Example post - Example\n\n- URL: https://example.com/post\n- Type: #capture\n- Description: What the page says.\n"))
        XCTAssertEqual(key("captureStatus"), "done")
        XCTAssertEqual(key("captureMetadataStatus"), "done")
        XCTAssertNil(key("captureDailyFromTitle"), "the retitle finished")
        XCTAssertEqual(try vault.read(daily), "## [[Links]]\n\n- [[\(base)|Example post - Example]]\n", "the day's line follows the title")
    }

    func testTheDefaultProviderGivesTheTitleAndDescription() async throws {
        let provider = AIProviderConfig(id: "p1", provider: .anthropic, model: "claude-test", baseURL: nil, keyHint: "abcde")
        let reply = "Sure: {\"title\": \"Example post\", \"description\": \"A post about examples.\"}"
        let outcome = await CaptureEnrichment.run(vault, sources: sources(provider: provider, reply: reply))
        XCTAssertEqual(outcome.enriched, 1)
        XCTAssertTrue(note.contains("# Example post\n"))
        XCTAssertTrue(note.contains("- Description: A post about examples.\n"))
        XCTAssertEqual(key("captureProvider"), "anthropic")
        XCTAssertEqual(key("captureModel"), "claude-test")
        XCTAssertEqual(key("captureStatus"), "done")
        XCTAssertEqual(try vault.read(daily), "## [[Links]]\n\n- [[\(base)|Example post]]\n")
    }

    func testAProviderThatRefusesThePageIsNotAskedAgain() async throws {
        var refused = sources(provider: AIProviderConfig(id: "p1", provider: .anthropic, model: "m", baseURL: nil, keyHint: "abcde"))
        refused.complete = { _, _, _ in throw LLM.Failure(message: "too long", status: 400) }
        _ = await CaptureEnrichment.run(vault, sources: refused)
        XCTAssertEqual(key("captureStatus"), "done")
        XCTAssertTrue(note.contains("- Description: What the page says.\n"), "the page's own tags stay")
    }

    func testACaptureTheUserEditedIsSkippedUntouched() async throws {
        let edited = note.replacingOccurrences(of: "- Type: #capture", with: "- Type: #capture\n\nMy own words.")
        try edited.write(to: vault.url(for: "notes/\(base).md"), atomically: true, encoding: .utf8)
        let outcome = await CaptureEnrichment.run(vault, sources: sources())
        XCTAssertEqual(outcome.skipped, 1)
        XCTAssertEqual(key("captureStatus"), "skipped")
        XCTAssertTrue(note.contains("My own words.") && note.contains("# example.com\n"), "the body is left as the user wrote it")
    }
}
