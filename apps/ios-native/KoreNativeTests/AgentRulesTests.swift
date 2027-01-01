import XCTest
@testable import Kore_Native

/// The vault's rules for agents: the note Settings opens, and what Kore's own chat is told.
@MainActor
final class AgentRulesTests: XCTestCase {
    private var root: URL!
    private var vault: Vault!

    private let kit = "---\ncyber_brain: \"0.7\"\npaths:\n  system: Brain\n---\n\n<!-- cyber-brain:begin v0.7 -->\n# AGENTS.md\n\nRun brain.mjs brief.\n<!-- cyber-brain:end -->\n"

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        vault = Vault(root: root)
    }

    override func tearDown() async throws {
        VaultIndex.forget(root)
        try? FileManager.default.removeItem(at: root)
    }

    private func put(_ path: String, _ text: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    private func text(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }

    private func told() -> String {
        AgentProfiles.promptLines(vault: vault, profile: nil, canEdit: true, memoryKit: CyberBrainConfig.parse(text("AGENTS.md") ?? "") != nil).joined(separator: "\n")
    }

    // MARK: The note Settings opens

    func testAVaultWithoutRulesGetsAStarterThatClaudeCodeReadsToo() throws {
        let place = try AgentRules.open(in: vault)
        XCTAssertEqual(place, AgentRules.Place(path: "AGENTS.md", written: ["AGENTS.md", "CLAUDE.md"]))
        XCTAssertTrue(text("AGENTS.md")?.hasPrefix("# Agent rules\n") == true)
        XCTAssertTrue(text("CLAUDE.md")?.contains("\n@AGENTS.md\n") == true)
    }

    func testRulesAlreadyWrittenOpenAsTheyAre() throws {
        try put("AGENTS.md", "# Mine\n")
        XCTAssertEqual(try AgentRules.open(in: vault).path, "AGENTS.md")
        XCTAssertEqual(text("AGENTS.md"), "# Mine\n")
        XCTAssertNil(text("CLAUDE.md"), "rules written by hand get no second file")
    }

    func testRulesKeptInClaudeFileOpenThere() throws {
        try put("CLAUDE.md", "# Mine\n\n- Ask first.\n")
        XCTAssertEqual(try AgentRules.open(in: vault).path, "CLAUDE.md")
        XCTAssertNil(text("AGENTS.md"))
    }

    func testAnEmptyFileOrAPointerToNothingGetsTheStarter() throws {
        try put("AGENTS.md", "\n")
        try put("CLAUDE.md", "# CLAUDE.md\r\n\r\nFollow the contract:\r\n\r\n@AGENTS.md\r\n")
        XCTAssertEqual(try AgentRules.open(in: vault).path, "AGENTS.md")
        XCTAssertTrue(text("AGENTS.md")?.contains("# Agent rules") == true)
        XCTAssertTrue(text("CLAUDE.md")?.hasSuffix("@AGENTS.md\r\n") == true, "left as it was")
    }

    func testRulesWrittenAroundAPointerStillCount() throws {
        try put("CLAUDE.md", "@AGENTS.md\n\n- Ask first.\n")
        XCTAssertEqual(try AgentRules.open(in: vault).path, "CLAUDE.md")
        XCTAssertTrue(told().contains("Ask first."))
    }

    func testRulesThatCannotBeReadAreNotReplacedByOthers() throws {
        try Data([0xFF, 0xFE, 0x00, 0xD8]).write(to: root.appendingPathComponent("AGENTS.md"))
        try put("CLAUDE.md", "- Older rule.\n")
        XCTAssertThrowsError(try AgentRules.open(in: vault))
        XCTAssertNil(AgentRules.prompt(in: vault))
    }

    func testAKitVaultOpensOnTheUsersOwnRules() throws {
        try put("AGENTS.md", kit)
        XCTAssertEqual(try AgentRules.open(in: vault), AgentRules.Place(path: "AGENTS.md", heading: "My rules", written: ["AGENTS.md"]))
        let once = try XCTUnwrap(text("AGENTS.md"))
        XCTAssertTrue(once.hasPrefix(kit), "the kit's part stays as it was")
        XCTAssertTrue(once.contains("\n## My rules\n"))
        XCTAssertEqual(try AgentRules.open(in: vault).written, [])
        XCTAssertEqual(text("AGENTS.md"), once, "the heading is added once")
    }

    func testRulesStillArrivingAreNotWrittenOver() throws {
        XCTAssertThrowsError(try AgentRules.open(in: vault, arriving: true))
        XCTAssertThrowsError(try AgentRules.openProfile(in: vault, arriving: true))
        XCTAssertNil(text("AGENTS.md"))
        XCTAssertNil(text("agents/user.md"))
        try put("AGENTS.md", "# Mine\n")
        XCTAssertEqual(try AgentRules.open(in: vault, arriving: true).path, "AGENTS.md")
    }

    // MARK: About you

    func testAboutYouIsTheProfileTheVaultsAgentsRead() throws {
        XCTAssertEqual(try AgentRules.openProfile(in: vault).path, "agents/user.md")
        XCTAssertTrue(text("agents/user.md")?.hasPrefix("# About you\n") == true)
        try put("AGENTS.md", kit)
        try put("Brain/identity/USER.md", "# User\n\nAda.\n")
        XCTAssertEqual(try AgentRules.openProfile(in: vault), AgentRules.Place(path: "Brain/identity/USER.md"))
        try put("AGENTS.md", kit.replacingOccurrences(of: "paths:", with: "private: true\npaths:"))
        XCTAssertEqual(try AgentRules.openProfile(in: vault).path, "Brain/identity/USER.md", "a private kit keeps its profile")
        XCTAssertEqual(text("Brain/identity/USER.md"), "# User\n\nAda.\n")
    }

    // MARK: What Kore's chat is told

    func testTheChatFollowsTheRules() throws {
        XCTAssertFalse(told().contains("rules"), "nothing to follow yet")
        try put("AGENTS.md", "---\nid: 1\n---\n# Mine\n\n- Meeting notes go in Meetings/.\n")
        XCTAssertTrue(told().contains("Meeting notes go in Meetings/."))
        XCTAssertFalse(told().contains("id: 1"))
    }

    func testPrivateRulesNeverReachTheChat() throws {
        try put("AGENTS.md", "---\nprivate: true\n---\n# Mine\n\n- Secret habit.\n")
        try put("CLAUDE.md", "# Other\n\n- Older rule.\n")
        XCTAssertTrue(AgentRules.summary(in: vault).hasPrefix("Private"))
        XCTAssertFalse(told().contains("Secret habit"))
        XCTAssertFalse(told().contains("Older rule"), "hidden rules are not swapped for others")
    }

    func testAKitVaultsChatGetsOnlyTheUsersOwnRules() throws {
        try put("AGENTS.md", kit + "\n## My rules\n\n- Never touch Journal/.\n")
        XCTAssertTrue(told().contains("Never touch Journal/."))
        XCTAssertFalse(told().contains("brain.mjs"), "the chat has the kit's tools, not its scripts")
    }

    func testAKitVaultWithoutOwnRulesAddsNothing() throws {
        try put("AGENTS.md", kit)
        XCTAssertNil(AgentRules.prompt(in: vault))
    }

    // MARK: The file's name

    func testFilesAgentsLookUpByNameKeepItWhenRetitled() throws {
        for path in ["AGENTS.md", "CLAUDE.md", "agents/user.md", "agents/quill/soul.md", "agents/quill/memory.md", "agents/memory/facts.md"] {
            XCTAssertTrue(AgentRules.keepsName(path, in: vault), path)
        }
        for path in ["notes/agents.md", "Work/AGENTS.md", "agents/skills/recap.md", "Brain/identity/USER.md"] {
            XCTAssertFalse(AgentRules.keepsName(path, in: vault), path)
        }
        XCTAssertNil(TitleRename.stem(for: "House rules", at: "AGENTS.md", in: vault))
        XCTAssertNotNil(TitleRename.stem(for: "House rules", at: "notes/agents.md", in: vault), "any other note takes its title")
        try put("AGENTS.md", kit)
        XCTAssertTrue(AgentRules.keepsName("Brain/identity/USER.md", in: vault))
    }
}
