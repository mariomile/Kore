import XCTest

/// The agents a person brings: Kore's skills installed for them, a key to
/// reach the vault from outside, an automation, an MCP server of their own,
/// Codex, and a provider whose model keeps the vault's memory. Claude Code and
/// Codex are ci/flow-claude.py and ci/flow-codex.py, the model ci/flow-web.py.
final class OwnAgentsFlowUITests: KoreFlowTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    /// The app with `name`'s stand-in as the one its login shell finds.
    private func launchBeside(_ name: String) throws -> XCUIApplication {
        guard let folder = env[name] else { throw XCTSkip("only on CI: \(name) names a stand-in") }
        return launch(environment: ["ZDOTDIR": folder])
    }

    private func click(_ app: XCUIApplication, _ button: String) {
        let found = named(app, button)
        XCTAssertTrue(found.waitForExistence(timeout: 10), "there is \(button)")
        reveal(app, found)
        found.click()
    }

    /// Clicks the Remove nearest to `row`: each agent of the page has one.
    private func remove(_ app: XCUIApplication, beside row: String) throws {
        let line = named(app, row)
        reveal(app, line)
        let buttons = app.buttons.matching(NSPredicate(format: "label == 'Remove'")).allElementsBoundByIndex
        try XCTUnwrap(buttons.min { abs($0.frame.midY - line.frame.midY) < abs($1.frame.midY - line.frame.midY) }, "\(row) has a Remove").click()
    }

    private func type(_ app: XCUIApplication, _ words: String, in placeholder: String) {
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue == %@", placeholder)).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "a field asks “\(placeholder)”")
        reveal(app, field)
        field.click()
        app.typeText(words)
    }

    private func knob(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        let box = app.checkBoxes[title].firstMatch
        return box.waitForExistence(timeout: 5) ? box : app.switches[title].firstMatch
    }

    private func ask(_ app: XCUIApplication, _ model: String, _ question: String) {
        menu(app, "Chat")
        let chip = element(app, "chat.model")
        XCTAssertTrue(chip.waitForExistence(timeout: 15), "the chat opens")
        chip.click()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'model-' AND (identifier BEGINSWITH %@ OR label CONTAINS %@)", model, model)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "\(model) can be picked")
        row.click()
        let field = element(app, "chat.composer")
        field.click()
        field.typeText(question + "\r")
    }

    // MARK: Connect Agents > Advanced

    func testTheSkillsAreInstalledAndRemoved() throws {
        guard env["CI"] == "true" || env["KORE_UITEST_LIBRARY"] != nil else { throw XCTSkip("only on CI: the skills are this Mac's own") }
        let app = launch()
        openSettings(app, page: "Connect Agents")
        click(app, "Advanced")
        click(app, "Install skills")
        XCTAssertTrue(named(app, "Install skills").waitForNonExistence(timeout: 10), "they are in, nothing is left to install")
        shot(app, "skills-installed")
        // The runner's own home is a container: the page says where they are.
        let place = holding(app, ".agents/skills")
        let folder = URL(fileURLWithPath: ((place.value as? String).flatMap { $0.isEmpty ? nil : $0 }) ?? place.label)
        func installed() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix("kore-") } }
        let names = installed()
        XCTAssertTrue(names.contains("kore-markdown"), "the skills are in \(folder.path): \(names)")
        XCTAssertTrue(names.contains { $0.hasPrefix("kore-graph-") }, "one is about this vault")
        XCTAssertTrue(noteText("kore-markdown/SKILL.md", in: folder).hasPrefix("---\nname: kore-markdown"), "each is a skill an agent can load")
        try remove(app, beside: "kore-canvas")
        XCTAssertTrue(comesTrue { installed().isEmpty }, "and Remove takes them all")
    }

    func testRemoteAccessAnswersOnlyWithItsKey() throws {
        let app = launch()
        openSettings(app, page: "Connect Agents")
        click(app, "Advanced")
        let on = knob(app, "Remote access")
        XCTAssertTrue(on.exists, "Advanced has Remote access")
        reveal(app, on)
        on.click()
        XCTAssertTrue(named(app, "On, only on this Mac").waitForExistence(timeout: 30), "it runs, without Tailscale only here")
        shot(app, "remote-access-on")
        XCTAssertEqual(status(key: "not-the-key"), 401, "a wrong key is refused")
        click(app, "Copy token")
        XCTAssertTrue(named(app, "Copied").waitForExistence(timeout: 5))
        let key = try XCTUnwrap(NSPasteboard.general.string(forType: .string))
        XCTAssertEqual(status(key: key), 200, "its own is let in")

        type(app, "Grokflow bot", in: "Agent name, e.g. Grok bot")
        click(app, "Add agent")
        XCTAssertTrue(named(app, "Grokflow bot").waitForExistence(timeout: 10), "an agent gets a key of its own")
        click(app, "Copy key")
        XCTAssertTrue(comesTrue { ![nil, key].contains(NSPasteboard.general.string(forType: .string)) }, "a different one")
        let own = try XCTUnwrap(NSPasteboard.general.string(forType: .string))
        XCTAssertTrue(comesTrue { self.status(key: own) == 200 }, "which is let in")
        try remove(app, beside: "Grokflow bot")
        XCTAssertTrue(comesTrue { self.status(key: own) == 401 }, "until the agent is removed")

        reveal(app, on)
        on.click()
        XCTAssertTrue(comesTrue { self.status(key: key) == nil }, "off, nothing answers")
    }

    /// What Kore's server answers to `initialize`; nil when none listens.
    private func status(key: String) -> Int? {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:8765/mcp")!, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "authorization")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "accept")
        request.httpBody = Data(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"flow","version":"1"}}}"#.utf8)
        var status: Int?
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { _, response, _ in
            status = (response as? HTTPURLResponse)?.statusCode
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 12)
        return status
    }

    // MARK: AI in Kore

    /// A personality can answer with its own model, whatever the chat uses.
    func testANewPersonalityTakesItsOwnModel() throws {
        let app = try launchBeside("KORE_UITEST_CLAUDE")
        openSettings(app, page: "AI in Kore")
        click(app, "New personality")
        type(app, "Harbourflow", in: "Name, like Atlas")
        pick(app, "Claude Code", from: element(app, "personality.model"))
        shot(app, "personality-model")
        click(app, "Create")
        XCTAssertTrue(comesTrue { self.noteText("agents/harbourflow/soul.md").contains("provider: claude-cli") }, "its soul names the model")
    }

    /// Its model changes on its row, and the trash takes its whole folder, with Undo over Settings.
    func testAPersonalityChangesItsModelAndComesBackFromTheTrash() throws {
        let folder = flowRoot().appending(path: "agents/quillflow")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "---\nprovider: google\nmodel: gemini-3-pro\n---\n\n# Quillflow\n\nYou write.\n".write(to: folder.appending(path: "soul.md"), atomically: true, encoding: .utf8)
        try "# Quillflow\n".write(to: folder.appending(path: "memory.md"), atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let app = try launchBeside("KORE_UITEST_CLAUDE")
        openSettings(app, page: "AI in Kore")
        let model = element(app, "personality.model.quillflow")
        XCTAssertTrue(model.waitForExistence(timeout: 10), "the row has its model")
        reveal(app, model)
        XCTAssertTrue((model.label + model.title).contains("gemini-3-pro"), "one written by hand is named: \(model.label) \(model.title)")
        pick(app, "Claude Code", from: model)
        XCTAssertTrue(comesTrue { self.noteText("agents/quillflow/soul.md").contains("provider: claude-cli") }, "its soul keeps the pick")
        XCTAssertFalse(noteText("agents/quillflow/soul.md").contains("gemini"), "without the other one's model")
        shot(app, "personality-row")

        element(app, "personality.trash.quillflow").click()
        XCTAssertTrue(model.waitForNonExistence(timeout: 10), "it left the list")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "with its whole folder")
        let undo = element(app, "notice.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "Settings itself offers Undo")
        shot(app, "personality-undo")
        undo.click()
        XCTAssertTrue(model.waitForExistence(timeout: 10), "and it is back")
        XCTAssertFalse(noteText("agents/quillflow/memory.md").isEmpty, "memory included")
    }

    /// Two automations: one whose gate script finds nothing to do, one that
    /// Claude Code runs.
    func testAnAutomationIsGatedThenRuns() throws {
        let app = try launchBeside("KORE_UITEST_CLAUDE")
        openSettings(app, page: "AI in Kore")
        // Automations run on the default model, whatever a chat was given.
        let model = element(app, "model-default")
        XCTAssertTrue(model.waitForExistence(timeout: 10), "Settings says which model automations run on")
        pick(app, "Sonnet", from: model)
        XCTAssertTrue(comesTrue(within: 5) { (model.label + model.title).contains("Sonnet") }, "Claude Code is the one")
        automation(app, "Quietflow", asks: "Write the quay report", gate: "true")
        press(app, "run", "Quietflow")
        press(app, "history", "Quietflow")
        XCTAssertTrue(named(app, "Skipped: the gate script found nothing to do").waitForExistence(timeout: 20), "a quiet gate wakes no agent")
        XCTAssertTrue(noteText("Routineflow report.md").isEmpty, "so nothing is written")
        shot(app, "automation-skipped")
        delete(app, "Quietflow")

        automation(app, "Reportflow", asks: "Write the quay report", gate: nil)
        press(app, "run", "Reportflow")
        press(app, "history", "Reportflow", within: 40)
        shot(app, "automation-ran")
        XCTAssertTrue(noteText("Routineflow report.md").contains("Nothing new at the quay."), "the agent wrote its note")
        XCTAssertTrue(holding(app, "Routineflow report").waitForExistence(timeout: 20), "the history says which")
        delete(app, "Reportflow")
    }

    private func automation(_ app: XCUIApplication, _ name: String, asks prompt: String, gate: String?) {
        click(app, "New automation")
        type(app, name, in: "Name, like Morning brief")
        for (words, placeholder) in [(prompt, "What should the agent do"), (gate, "Gate script (optional)")] {
            guard let words else { continue }
            let area = holding(app, placeholder)
            XCTAssertTrue(area.waitForExistence(timeout: 5), "the form asks “\(placeholder)”")
            reveal(app, area)
            point(app, area.frame).click()
            app.typeText(words)
        }
        click(app, "Save")
        XCTAssertTrue(element(app, "automation.edit.\(name)").waitForExistence(timeout: 10), "\(name) is listed")
    }

    /// Presses a button of one automation's row: the vault can hold others.
    private func press(_ app: XCUIApplication, _ button: String, _ name: String, within seconds: Double = 10) {
        let found = element(app, "automation.\(button).\(name)")
        XCTAssertTrue(found.waitForExistence(timeout: seconds), "\(name) has its \(button)")
        reveal(app, found)
        found.click()
    }

    private func delete(_ app: XCUIApplication, _ name: String) {
        element(app, "automation.delete.\(name)").click()
        XCTAssertTrue(element(app, "automation.edit.\(name)").waitForNonExistence(timeout: 5), "\(name) is gone")
    }

    func testAnMCPServerOfOnesOwnReachesClaudeCode() throws {
        let app = try launchBeside("KORE_UITEST_CLAUDE")
        openSettings(app, page: "AI in Kore")
        click(app, "Add MCP server")
        type(app, "tidesflow", in: "Name, like linear")
        type(app, "/usr/bin/true --tides", in: "npx -y @modelcontextprotocol/server-github")
        let command = app.textFields.matching(NSPredicate(format: "value == '/usr/bin/true --tides'")).firstMatch
        XCTAssertTrue(command.exists, "the command is typed")
        app.buttons["Add"].firstMatch.click()
        XCTAssertTrue(named(app, "tidesflow").waitForExistence(timeout: 10), "the server is listed")
        shot(app, "own-mcp")
        app.typeKey(.escape, modifierFlags: [])
        ask(app, "model-claude-cli/sonnet", "Which servers do you have?")
        XCTAssertTrue(holding(app, "Servers: kore-pages, tidesflow.").waitForExistence(timeout: 40), "Claude Code starts with it")

        openSettings(app, page: "AI in Kore")
        click(app, "Delete tidesflow")
        XCTAssertTrue(named(app, "tidesflow").waitForNonExistence(timeout: 5), "and it can be taken away")
    }

    func testCodexChangesANote() throws {
        let app = try launchBeside("KORE_UITEST_CODEX")
        XCTAssertTrue(noteText("Codexflow note.md").contains("Monday"), "ci/flow-codex.py seeds the note")
        ask(app, "model-codex-cli/", "Move the check to Tuesday")
        XCTAssertTrue(holding(app, "The crane is checked on Tuesday now.").waitForExistence(timeout: 40), "Codex answers")
        XCTAssertTrue(noteText("Codexflow note.md").contains("Tuesday"), "and the note has changed")
        shot(app, "codex-answer")
    }

    /// A provider of one's own, and the four things its model does to the
    /// vault's memory: a fact, a loop, a decision, something forgotten.
    func testAProvidersModelKeepsTheMemory() throws {
        guard let web = env["KORE_UITEST_WEB"] else { throw XCTSkip("no ci/flow-web.py") }
        let app = launch()
        openSettings(app, page: "AI in Kore")
        click(app, "Add a provider")
        let provider = named(app, "Anthropic")
        XCTAssertTrue(provider.waitForExistence(timeout: 5), "the form starts on Anthropic")
        reveal(app, provider)
        pick(app, "OpenAI-compatible", from: provider)
        let base = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Base URL'")).firstMatch
        XCTAssertTrue(base.waitForExistence(timeout: 5), "one with an address of its own")
        reveal(app, base)
        base.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText(web + "/v1")
        app.buttons["Add"].firstMatch.click()
        let remove = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove OpenAI-compatible'")).firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "the provider is listed")
        shot(app, "provider-added")
        app.typeKey(.escape, modifierFlags: [])

        ask(app, "Local model", "Keep what we said about the harbour")
        XCTAssertTrue(holding(app, "Memoryflow is all kept.").waitForExistence(timeout: 60), "its model answers")
        shot(app, "memory-kept")
        let harbour = noteText("Memoryflow harbour.md")
        XCTAssertTrue(harbour.contains("The memoryflow pilot is called Vesna"), "the fact is in its note: \(harbour)")
        XCTAssertFalse(harbour.contains("siren"), "what is forgotten has left it")
        XCTAssertTrue(harbour.contains("lamp is green"), "and nothing else has")
        XCTAssertTrue(noteText("System/memory/loops.md").contains("Memoryflow buoy to repaint"), "the loop is open")
        XCTAssertTrue(noteText("System/memory/exclusions.md").contains("memoryflow siren"), "what is forgotten stays out")
        let day = todayPath.dropFirst("daily/".count).dropLast(".md".count)
        XCTAssertTrue(noteText("System/memory/decisions/\(day)-memoryflow-night-landings.md").contains("No memoryflow landings after ten"), "the decision has its note")

        openSettings(app, page: "AI in Kore")
        reveal(app, remove)
        remove.click()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 5), "and the provider can be removed")
    }
}
