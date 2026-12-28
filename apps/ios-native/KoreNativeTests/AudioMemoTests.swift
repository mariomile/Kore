import XCTest
@testable import Kore_Native

final class AudioMemoTests: XCTestCase {
    func testIdentityRoundTrip() throws {
        let memo = try XCTUnwrap(AudioMemoIdentity.parse(fileName: "audio-memo-2026-06-11-153022-845.m4a"))
        XCTAssertEqual(memo.base, "audio-memo-2026-06-11-153022-845")
        XCTAssertEqual(memo.title, "Audio memo 2026-06-11 15:30:22")
        XCTAssertEqual(memo.audioPath(in: "assets"), "assets/audio-memo-2026-06-11-153022-845.m4a")
        XCTAssertEqual(memo.mime, "audio/mp4")
        XCTAssertNil(AudioMemoIdentity.parse(fileName: "audio-memo-2026-06-11-253022-845.m4a"), "no 25th hour")
        XCTAssertNil(AudioMemoIdentity.parse(fileName: "audio-memo-2026-06-11-153022-845.part-001.m4a"), "Mac session segments are left to the Mac")
        XCTAssertNil(AudioMemoIdentity.parse(fileName: "notes.m4a"))
        let made = AudioMemoIdentity.make(at: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(AudioMemoIdentity.parse(fileName: "\(made.base).m4a")?.base, made.base)
    }

    private let memo = AudioMemoIdentity.parse(fileName: "audio-memo-2026-06-11-153022-845.m4a")!

    func testTranscriptNote() {
        let note = AudioMemoText.note(memo, audioPath: "assets/\(memo.fileName)", title: "Dentist on Friday", body: "Call the dentist.")
        XCTAssertEqual(note, "---\naliases: [audio-memo-2026-06-11-153022-845]\n---\n\n# Dentist on Friday\n\n[Recording](assets/audio-memo-2026-06-11-153022-845.m4a)\n\nCall the dentist.\n")
    }

    // MARK: Where the files go

    private func vault(obsidian: String?) throws -> Vault {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("memo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        if let obsidian { try obsidian.write(to: root.appendingPathComponent(".obsidian/app.json"), atomically: true, encoding: .utf8) }
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return Vault(root: root)
    }

    /// One recording made `audio-memos/`, `notes/` and `attachments/` beside the
    /// vault's own `assets/`. It goes with the other attachments, nothing else.
    @MainActor
    func testARecordingGoesInTheAttachmentFolder() throws {
        let vault = try vault(obsidian: #"{"attachmentFolderPath": "assets", "newFileLocation": "folder", "newFileFolderPath": "inbox"}"#)
        let take = FileManager.default.temporaryDirectory.appendingPathComponent("take-\(UUID().uuidString).m4a")
        try Data("audio".utf8).write(to: take)
        let memo = try AudioMemos.capture(take, in: vault)
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.url(for: "assets/\(memo.fileName)").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.url(for: AudioMemoIdentity.legacyDirectory).path), "no audio-memos folder")
        XCTAssertEqual(AudioMemos.audioPath(memo, vault: vault), "assets/\(memo.fileName)")
        XCTAssertEqual(AudioMemos.pending(in: vault).map(\.base), [memo.base])
    }

    @MainActor
    func testAnOlderRecordingIsStillFoundWhereItWas() throws {
        let vault = try vault(obsidian: #"{"attachmentFolderPath": "assets"}"#)
        try FileManager.default.createDirectory(at: vault.url(for: "audio-memos"), withIntermediateDirectories: true)
        try Data("audio".utf8).write(to: vault.url(for: "audio-memos/\(memo.fileName)"))
        XCTAssertEqual(AudioMemos.audioPath(memo, vault: vault), "audio-memos/\(memo.fileName)")
        XCTAssertEqual(AudioMemos.pending(in: vault).map(\.base), [memo.base])
        // Its transcript, filed in `notes/` as before, still counts.
        try FileManager.default.createDirectory(at: vault.url(for: "notes"), withIntermediateDirectories: true)
        try "# T".write(to: vault.url(for: "notes/\(memo.base).md"), atomically: true, encoding: .utf8)
        XCTAssertEqual(AudioMemos.pending(in: vault).count, 0)
    }

    func testAPastedFileGoesInTheAttachmentFolder() throws {
        let vault = try vault(obsidian: #"{"attachmentFolderPath": "assets"}"#)
        let name = try vault.saveAttachment(Data("png".utf8), named: "shot.png")
        XCTAssertEqual(name, "shot.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.url(for: "assets/shot.png").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.url(for: "attachments").path), "no attachments folder beside assets")
        XCTAssertEqual(try vault.saveAttachment(Data("other".utf8), named: "shot.png"), "shot 2.png")
    }

    func testBacklinkCreatesTheSection() {
        let out = AudioMemoText.addBacklink(to: "- [ ] Task\n", memo: memo, title: "Dentist [on] Friday", targetTitle: "Audio memos")
        XCTAssertEqual(out, "- [ ] Task\n\n## [[Audio memos]]\n\n- [[audio-memo-2026-06-11-153022-845|Dentist on Friday]]\n")
        XCTAssertEqual(AudioMemoText.addBacklink(to: "", memo: memo, title: "T", targetTitle: "Audio memos"), "## [[Audio memos]]\n\n- [[audio-memo-2026-06-11-153022-845|T]]\n")
    }

    func testBacklinkJoinsTheExistingList() {
        let source = "## [[Audio memos]]\n\n- [[audio-memo-2026-06-10-090000-001|Earlier]]\n\n## Notes\nText\n"
        let out = AudioMemoText.addBacklink(to: source, memo: memo, title: "Now", targetTitle: "Audio memos")
        XCTAssertEqual(out, "## [[Audio memos]]\n\n- [[audio-memo-2026-06-10-090000-001|Earlier]]\n- [[audio-memo-2026-06-11-153022-845|Now]]\n\n## Notes\nText\n")
    }

    func testBacklinkUpgradesAPlainHeading() {
        let out = AudioMemoText.addBacklink(to: "## Audio memos\n", memo: memo, title: "Now", targetTitle: "Audio memos")
        XCTAssertEqual(out, "## [[Audio memos]]\n\n- [[audio-memo-2026-06-11-153022-845|Now]]\n")
    }

    func testTheBacklinkIsTheTombstone() {
        XCTAssertTrue(AudioMemoText.hasBacklink("- [[audio-memo-2026-06-11-153022-845|Title]]", memo: memo))
        XCTAssertFalse(AudioMemoText.hasBacklink("- [[audio-memo-2026-06-11-153023-001|Other]]", memo: memo), "a sibling memo is not this one's tombstone")
    }

    func testEnrichmentPicksASmallModel() {
        let openai = AIProviderConfig(id: "1", provider: .openai, model: "gpt-6.2-astra", baseURL: nil, keyHint: "")
        let router = AIProviderConfig(id: "2", provider: .openrouter, model: "openrouter/auto", baseURL: nil, keyHint: "")
        let claude = AIProviderConfig(id: "3", provider: .anthropic, model: "claude-opus-5-5", baseURL: nil, keyHint: "")
        XCTAssertEqual(AudioMemoEnrichment.pick([router, openai, claude], defaultID: "3")?.model, "claude-haiku-4-5")
        XCTAssertEqual(AudioMemoEnrichment.pick([router, openai], defaultID: "2")?.model, "gpt-5.4-nano", "OpenRouter has no small model")
        XCTAssertNil(AudioMemoEnrichment.pick([router], defaultID: "2"))
    }

    func testTitles() {
        XCTAssertEqual(AudioMemoEnrichment.normalizedTitle("\"Dentist\" call.\nsecond line"), "\"Dentist\" call")
        XCTAssertNil(AudioMemoEnrichment.normalizedTitle("  \n "))
        XCTAssertEqual(AudioMemoEnrichment.fallbackTitle("book the dentist for friday morning please and thanks. Then more.", fallback: "F"), "Book the dentist for friday morning please and")
        XCTAssertEqual(AudioMemoEnrichment.fallbackTitle("", fallback: "Audio memo"), "Audio memo")
    }

    func testFormattedReplyIsParsedThroughAFence() throws {
        let reply = "```json\n{\"title\": \"Dentist\", \"body\": \"Call the dentist.\"}\n```"
        let parsed = try XCTUnwrap(AudioMemoEnrichment.parseFormatted(reply))
        XCTAssertEqual(parsed.title, "Dentist")
        XCTAssertEqual(parsed.body, "Call the dentist.")
        XCTAssertNil(AudioMemoEnrichment.parseFormatted("sorry, no"))
    }

    func testFormattingMustKeepEveryWordAndNumber() {
        let raw = "call the dentist at 3 30 on june 11 and pay 20 euros"
        XCTAssertTrue(AudioMemoEnrichment.retainsContent(transcript: raw, formatted: "Call the dentist at 3 30 on June 11, and pay 20 euros."))
        XCTAssertFalse(AudioMemoEnrichment.retainsContent(transcript: raw, formatted: "Call the dentist on June 11."), "dropped words")
        XCTAssertFalse(AudioMemoEnrichment.retainsContent(transcript: raw, formatted: "Call the dentist at 3 30 on June 11 and pay 30 euros"), "changed number")
        XCTAssertFalse(AudioMemoEnrichment.retainsContent(transcript: "pay 20 dollars", formatted: "Pay -20 dollars"), "a number's sign matters")
    }
}
