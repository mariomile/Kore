import XCTest

/// Connect GitHub from the Mac (Tauri's connect-github dialog): Settings >
/// Sync opens it, the repository step leads to the sign-in step with GitHub's
/// device code and the token path. CI has no GitHub account, so the flow
/// stops before a sign-in.
final class GitHubConnectFlowUITests: KoreFlowTestCase {
    /// A button by its words (a Kore button's icon may join its label).
    private func button(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    func testConnectGitHubWalksToTheSignInStep() {
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        menu(app, "Settings…")
        let sync = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Sync' OR value == 'Sync'")).firstMatch
        let opened = sync.waitForExistence(timeout: 10)
        shot(app, "settings-open")
        XCTAssertTrue(opened, "Settings opens")
        sync.click()
        let connect = element(app, "settings.connectGitHub")
        XCTAssertTrue(connect.waitForExistence(timeout: 10), "a vault without a repository offers Connect GitHub")
        connect.click()

        let name = element(app, "github.repoName")
        XCTAssertTrue(name.waitForExistence(timeout: 10), "the dialog starts on the repository step, a new private one by default")
        shot(app, "github-repo-step")
        button(app, "Use an existing repository").click()
        let existing = element(app, "github.existing")
        XCTAssertTrue(existing.waitForExistence(timeout: 5), "an existing repository takes owner/name")
        existing.click()
        existing.typeText("octo/notes")
        button(app, "Continue").click()

        XCTAssertTrue(button(app, "Sign in with GitHub").waitForExistence(timeout: 10), "the sign-in step offers GitHub's own sign-in")
        button(app, "Use a personal access token instead").click()
        XCTAssertTrue(element(app, "github.token").waitForExistence(timeout: 5), "the token path asks for the token")
        XCTAssertTrue(button(app, "Create a token").exists, "with a link that makes one for octo/notes")
        shot(app, "github-token-step")
        button(app, "Cancel").click()
        XCTAssertFalse(element(app, "github.token").waitForExistence(timeout: 2), "Cancel closes it")
    }
}
