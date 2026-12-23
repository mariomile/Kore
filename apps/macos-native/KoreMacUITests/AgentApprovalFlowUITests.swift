import XCTest

/// Letting AI apps in, on the Mac: the dialog a browser page opens, Settings >
/// Connect Agents, an app's own dialog, Disconnect and the new key. Kore Cloud
/// is the iPhone's ci/flow-cloud.py, at KORE_UITEST_CLOUD; without it only the
/// page with no Kore Cloud runs.
final class AgentApprovalFlowUITests: KoreFlowTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    /// The app on a test Cloud of its own (`key` names it).
    private func start(cloud key: String?, dark: Bool = false) throws -> XCUIApplication {
        var extra: [String] = []
        if dark { extra += ["-kore.mac.theme", "midnight"] }
        if let key {
            guard let url = env["KORE_UITEST_CLOUD"], let vault = env["KORE_UITEST_VAULT"] else { throw XCTSkip("no ci/flow-cloud.py") }
            extra += ["-KoreDemoKoreCloudURL", url, "-KoreDemoKoreCloudKey", "\(key)-\(UUID().uuidString)", "-KoreDemoKoreCloudOwner", "YES",
                      "-cloud.vault", URL(fileURLWithPath: vault, isDirectory: true).standardizedFileURL.path]
        }
        return launch(extra)
    }

    /// The page Kore Cloud shows in the browser, as a click on its button.
    /// `open` starts a copy of the app of its own: one left running took the
    /// front from every flow after.
    private func ask(_ app: XCUIApplication, _ id: String) {
        let cloud = (env["KORE_UITEST_CLOUD"] ?? "").addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        app.terminate()
        app.open(URL(string: "korenative://approve?url=\(cloud)&id=\(id)")!)
    }

    /// Settings > Connect Agents, picked as a person does: a page named at
    /// launch would stay there whatever the app picks later.
    private func openPage(_ app: XCUIApplication) {
        app.typeKey(",", modifierFlags: .command)
        let page = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Connect Agents' OR value == 'Connect Agents'")).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10), "Settings has Connect Agents")
        page.click()
    }

    /// Any element that says `text`: a dialog's title is a heading and a card's
    /// lines are read as one, so neither is a static text.
    private func see(_ app: XCUIApplication, _ text: String, _ what: String) {
        let says = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@ OR title CONTAINS %@", text, text, text)
        XCTAssertTrue(app.descendants(matching: .any).matching(says).firstMatch.waitForExistence(timeout: 10), what)
    }

    private func settle() { Thread.sleep(forTimeInterval: 0.8) }

    /// Whether an app's row says `words`: the page asks Kore Cloud again for a minute.
    private func row(_ app: XCUIApplication, _ name: String, says words: String) -> Bool {
        let row = element(app, "agent-\(name)")
        return row.waitForExistence(timeout: 10)
            && XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@ OR title CONTAINS %@", words, words, words), object: row)], timeout: 10) == .completed
    }

    func testTheNumberOnThePageLetsTheAppIn() throws {
        for dark in [false, true] {
            let app = try start(cloud: "allow", dark: dark)
            ask(app, "a11111111111111111111111111111aa")
            see(app, "Let ChatGPT use your notes?", "Kore says who asks")
            see(app, "It asks from chatgpt.com", "and from where")
            settle()
            shot(app, "approve-ask-\(dark ? "dark" : "light")")
            element(app, "access-read").click()
            element(app, "approve-47").click()
            see(app, "Approved. Your browser finishes connecting ChatGPT.", "the page's number is the approval")

            openPage(app)
            XCTAssertTrue(row(app, "ChatGPT", says: "Reads only"), "ChatGPT is connected, as it was let in")
            XCTAssertTrue(row(app, "Claude", says: "Reads and edits"))
            settle()
            shot(app, "approve-page-\(dark ? "dark" : "light")")
            element(app, "agent-Claude").click()
            see(app, "claude.ai", "where it signed in from")
            settle()
            shot(app, "approve-connected-\(dark ? "dark" : "light")")
            element(app, "agent-disconnect").click()
            XCTAssertTrue(element(app, "connect-Claude").waitForExistence(timeout: 10), "Claude is one to add again")
            app.terminate()
        }
    }

    /// An app that only calls itself ChatGPT: its site is in the dialog, and a
    /// wrong number ends the request.
    func testAWrongNumberConnectsNothing() throws {
        let app = try start(cloud: "wrong")
        ask(app, "b22222222222222222222222222222bb")
        see(app, "It asks from notes-helper.example", "the site says who it is")
        settle()
        shot(app, "approve-ask-unknown")
        element(app, "approve-12").click()
        see(app, "That wasn’t the number", "a wrong number is refused")
        settle()
        shot(app, "approve-wrong")
        ask(app, "a33333333333333333333333333333aa")
        see(app, "It asks from chatgpt.com", "a new request takes the ended one's place")
    }

    func testEveryAppHasOneButton() throws {
        for dark in [false, true] {
            let look = dark ? "dark" : "light"
            let app = try start(cloud: "connect", dark: dark)
            openPage(app)
            let chatGPT = element(app, "connect-ChatGPT")
            XCTAssertTrue(chatGPT.waitForExistence(timeout: 10))
            chatGPT.click()
            see(app, "Name, logo and your link inside", "ChatGPT takes Kore as a file")
            settle()
            shot(app, "approve-chatgpt-\(look)")
            element(app, "agent-copy-instead").click()
            XCTAssertTrue(app.buttons["Copy link and open ChatGPT"].firstMatch.waitForExistence(timeout: 5), "or its link")
            app.typeKey(.escape, modifierFlags: [])

            let other = element(app, "connect-Any other app")
            XCTAssertTrue(other.waitForExistence(timeout: 5))
            reveal(app, other)
            other.click()
            let newKey = element(app, "make-new-key")
            XCTAssertTrue(newKey.waitForExistence(timeout: 10), "this Mac made the Cloud")
            settle()
            shot(app, "approve-any-other-\(look)")
            newKey.click()
            see(app, "Make a new key?", "the old key's end is said first")
            settle()
            shot(app, "approve-new-key-\(look)")
            XCTAssertFalse(element(app, "new-key-confirm").isEnabled, "nothing happens without Cloudflare's token")
            app.terminate()
        }
    }

    func testWithoutKoreCloudThePageSaysWhereToStart() throws {
        let app = try start(cloud: nil)
        openPage(app)
        let setUp = element(app, "agents-set-up-cloud")
        XCTAssertTrue(setUp.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Needs Kore Cloud"].firstMatch.exists)
        settle()
        shot(app, "approve-no-cloud")
        setUp.click()
        XCTAssertTrue(setUp.waitForNonExistence(timeout: 5), "Sync is where Kore Cloud is set up")
    }
}
