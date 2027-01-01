import XCTest

/// Connect Agents, Rules: the vault's rules for agents open from Settings,
/// started for a vault that has none.
final class AgentRulesFlowUITests: KoreFlowTestCase {
    func testTheFirstPressStartsTheRules() {
        let vault = flowRoot("KORE_UITEST_RULES_VAULT")
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme], vault: "KORE_UITEST_RULES_VAULT")
            press(app, "Rules", shot: "rules-settings-\(theme)")
            XCTAssertTrue(holding(app, "Search the vault before you answer").waitForExistence(timeout: 15), "the starter opens")
            shot(app, "rules-starter-\(theme)")
            app.terminate()
        }
        XCTAssertTrue(noteText("AGENTS.md", in: vault).hasPrefix("# Agent rules\n"), "it is the file agents look for")
        XCTAssertTrue(noteText("CLAUDE.md", in: vault).contains("@AGENTS.md"), "and Claude Code finds it too")
    }

    func testAKitVaultOpensOnItsOwnersPart() {
        let vault = flowRoot("KORE_UITEST_KIT_RULES_VAULT")
        let app = launch(vault: "KORE_UITEST_KIT_RULES_VAULT")
        press(app, "Rules", shot: "rules-settings-kit")
        XCTAssertTrue(holding(app, "Write yours here.").waitForExistence(timeout: 15), "My rules is there")
        shot(app, "rules-kit")
        press(app, "About you", shot: "rules-about")
        XCTAssertTrue(holding(app, "Ada keeps the boats.").waitForExistence(timeout: 15), "the profile is the kit's")
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.appending(path: "agents/user.md").path), "no second profile")
    }

    private func press(_ app: XCUIApplication, _ name: String, shot tag: String) {
        openSettings(app, page: "Connect Agents")
        let row = element(app, "agent-\(name)")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Connect Agents has \(name)")
        reveal(app, row)
        shot(app, tag)
        row.click()
    }
}
