import XCTest

/// Connect Agents, Rules: the vault's rules for agents open from Settings,
/// started for a vault that has none.
final class AgentRulesFlowTests: KoreFlowTestCase {
    override var vaultName: String { "rules" }

    private var page: String { app.textViews.firstMatch.value as? String ?? "" }

    private func openRow(_ id: String) throws {
        try openSettings("Connect Agents")
        app.reveal(app.buttons["agent-rules"].firstMatch)
        shot("rules-settings-\(id)")
        tap(app.buttons[id].firstMatch)
    }

    func testTheFirstTapStartsTheRules() throws {
        launch(theme: scheme)
        try openRow("agent-rules")
        wait("the starter opens") { page.contains("Search the vault before you answer") }
        shot("rules-starter")
        XCTAssertEqual(read("AGENTS.md")?.hasPrefix("# Agent rules\n"), true, "it is the file agents look for")
        XCTAssertEqual(read("CLAUDE.md")?.contains("@AGENTS.md"), true, "and Claude Code finds it too")
    }

    func testAKitVaultOpensOnItsOwnersPart() throws {
        let steps = (1...60).map { "\($0). Step \($0) of the kit." }.joined(separator: "\n")
        try write("---\ncyber_brain: \"0.7\"\npaths:\n  system: System\n---\n\n<!-- cyber-brain:begin v0.7 -->\n# AGENTS.md\n\n\(steps)\n<!-- cyber-brain:end -->\n", to: "AGENTS.md")
        try write("# User\n\nAda keeps the boats.\n", to: "System/identity/USER.md")
        launch(theme: scheme)
        try openRow("agent-rules")
        wait("My rules is there") { page.contains("Write yours here.") }
        shot("rules-kit")
        try openRow("about-you")
        wait("the profile is the kit's") { page.contains("Ada keeps the boats.") }
        XCTAssertNil(read("agents/user.md"), "no second profile")
    }
}
