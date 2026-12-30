import XCTest
@testable import Kore_Native

/// A personality by hand: its pinned model, and its whole folder to the trash and back.
@MainActor
final class PersonalityTests: XCTestCase {
    private var root: URL!
    private var store: VaultStore!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        AgentProfiles.activeSlug = nil
    }

    override func tearDown() async throws {
        AgentProfiles.activeSlug = nil
        VaultIndex.forget(root)
        try? FileManager.default.removeItem(at: root)
    }

    private func text(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
    private var slugs: [String] { AgentProfiles.list(in: store.vault).map(\.slug) }

    func testAnotherModelReplacesTheOneWrittenByHandAndNothingElse() {
        let soul = "---\nprovider: google\nmodel: gemini-3-pro\naliases: [Ada]\n---\n\n# Quill\n\nYou write.\n"
        let pinned = AgentProfiles.pinning("codex-cli", in: soul)
        let profile = AgentProfiles.profile("quill", soul: pinned)
        XCTAssertEqual(profile.provider, "codex-cli")
        XCTAssertNil(profile.model, "a Gemini model means nothing to Codex")
        XCTAssertEqual(profile.aliases, ["Ada"])
        XCTAssertTrue(pinned.hasSuffix("# Quill\n\nYou write.\n"))
        XCTAssertNil(AgentProfiles.profile("quill", soul: AgentProfiles.pinning(nil, in: pinned)).provider, "back to the chat’s own")
    }

    func testTheMacsEnginesHaveTheirNamesOnTheIPhone() {
        func name(_ provider: String) -> String? { AgentProfiles.profile("a", soul: "---\nprovider: \(provider)\n---\n# A\n").providerName }
        XCTAssertEqual(name("claude-cli"), "Claude Code")
        XCTAssertEqual(name("google"), AICatalog.info(.google).label)
        XCTAssertEqual(name("something-else"), "something-else")
        XCTAssertNil(AgentProfiles.profile("a", soul: "# A\n").providerName)
    }

    func testATrashedPersonalityComesBackWholeAndActive() async throws {
        let quill = try AgentProfiles.create(named: "Quill", in: store.vault)
        try "drafts".write(to: root.appendingPathComponent("agents/quill/kept.txt"), atomically: true, encoding: .utf8)
        await store.load()
        AgentProfiles.activeSlug = quill.slug
        let gone = try await store.trashPersonality(quill)
        XCTAssertEqual(slugs, [])
        XCTAssertNil(AgentProfiles.activeSlug, "the plain assistant answers")
        XCTAssertNil(text("agents/quill/kept.txt"), "nothing is left behind")
        XCTAssertFalse(store.notes.contains { $0.path == quill.soulPath })

        let back = await store.restorePersonality(gone)
        XCTAssertTrue(back)
        XCTAssertEqual(slugs, ["quill"])
        XCTAssertEqual(AgentProfiles.activeSlug, "quill")
        XCTAssertEqual(text("agents/quill/kept.txt"), "drafts")
        XCTAssertTrue(store.notes.contains { $0.path == quill.soulPath }, "its notes are listed again")
    }

    func testUndoLeavesTheOnePickedMeanwhile() async throws {
        let quill = try AgentProfiles.create(named: "Quill", in: store.vault), atlas = try AgentProfiles.create(named: "Atlas", in: store.vault)
        AgentProfiles.activeSlug = quill.slug
        let gone = try await store.trashPersonality(quill)
        AgentProfiles.activeSlug = atlas.slug
        _ = await store.restorePersonality(gone)
        XCTAssertEqual(AgentProfiles.activeSlug, "atlas")
    }

    func testAPersonalityDoesNotReplaceANewOneOfItsName() async throws {
        let first = try AgentProfiles.create(named: "Quill", in: store.vault)
        let gone = try await store.trashPersonality(first)
        _ = try AgentProfiles.create(named: "Quill", provider: "codex-cli", in: store.vault)
        let back = await store.restorePersonality(gone)
        XCTAssertFalse(back)
        XCTAssertEqual(AgentProfiles.list(in: store.vault).map(\.provider), ["codex-cli"])
    }
}
