import XCTest
@testable import Kore_Native

/// What the chat's models can do with pages, with the trial run standing in.
final class PageToolsTests: XCTestCase {
    private let mark = #"<meta name="kore:page" content='{"name":"Quiet projects","reads":{"types":["project"]}}'>"#
    private var html: String {
        """
        <!doctype html>\(mark)<h1>Quiet projects</h1><p id="say">This page reads your notes. Open it in Kore to see it.</p>
        <script>
        const draw = async () => { const all = await kore.notes({ type: 'project' }); say.textContent = `${all.total} projects`; kore.summary(`${all.total} projects`) }
        kore.onchange = draw; draw()
        </script>
        """
    }

    private static let well = LivePageFindings(full: .init(items: 1, lines: ["Quiet projects", "1 project"], summary: try? LivePageSummary(text: "1 project", rows: [])),
                                               empty: .init(lines: ["Quiet projects", "Nothing is quiet"]))

    private struct Desk {
        let files: PageVault
        let tools: PageTools
        let memory: @Sendable (String) -> LivePageMemory
        var vault: Vault { tools.vault }
    }

    private func desk(_ findings: LivePageFindings = well, meanwhile: @escaping @Sendable (Vault) -> Void = { _ in }) throws -> Desk {
        let files = try PageVault(["Projects/Booking flow.md": "---\ntags: [type/project]\n---\n# Booking flow\n"])
        let vault = Vault(root: files.root), base = files.root.appendingPathComponent(".memory")
        let memory: @Sendable (String) -> LivePageMemory = { LivePageMemory(page: $0, in: base) }
        let tools = PageTools(vault: vault, index: files.index, guide: "How pages work", ready: ["people": html.replacingOccurrences(of: "Quiet projects", with: "People to get back to")], memory: memory) { _, _, _ in meanwhile(vault); return findings }
        return Desk(files: files, tools: tools, memory: memory)
    }

    private func refusal(_ desk: Desk, _ name: String, _ input: [String: Any], file: StaticString = #filePath, line: UInt = #line) async -> String {
        do {
            _ = try await desk.tools.run(name, input: input)
            XCTFail("it went through", file: file, line: line)
            return ""
        } catch { return error.localizedDescription }
    }

    func testAPageIsMadeUnderItsNameAndMayRead() async throws {
        let desk = try desk()
        let made = try await desk.tools.run("make_page", input: ["html": html])
        let path = "Pages/Quiet projects.html"
        XCTAssertEqual(try desk.vault.read(path), html)
        XCTAssertEqual(made.wrote, [path])
        XCTAssertEqual(made.activity.paths, [path])
        XCTAssertEqual(made.activity.changes, [NoteChange(path: path, before: nil, after: html)])
        XCTAssertTrue(made.text.contains("1 project"), made.text)
        XCTAssertTrue(desk.memory(path).allows(.init(types: ["project"])))
        // Its card says so at once, until a note it reads changes or is private.
        let door = desk.files.door(types: ["project"], daily: false), day = NoteTemplates.isoDay(Date())
        XCTAssertEqual(desk.memory(path).summary(try door.look(day: day))?.summary.text, "1 project")
        XCTAssertEqual(desk.memory(path).summary(try door.look(day: day))?.isCurrent, true)
        try desk.files.write("Projects/Atlas.md", "---\ntags: [type/project]\n---\n# Atlas\n")
        XCTAssertEqual(desk.memory(path).summary(try door.look(day: day))?.isCurrent, false)
        try desk.files.write("Projects/Atlas.md", "---\ntags: [type/project]\nprivate: true\n---\n# Atlas\n")
        XCTAssertNil(desk.memory(path).summary(try door.look(day: day)))
        // A second of the same name takes nobody's place.
        let second = try await desk.tools.run("make_page", input: ["html": html])
        XCTAssertEqual(second.wrote, ["Pages/Quiet projects 2.html"])
    }

    /// It may read, as it was asked for here; whether it may change is another question.
    func testAPageThatActsStillHasToAsk() async throws {
        let desk = try desk()
        let acting = html.replacingOccurrences(of: #"["project"]}}"#, with: #"["project"]},"changes":{"properties":["status"]}}"#)
            .replacingOccurrences(of: "draw()\n", with: "draw(); if (kore.acts) say.onclick = () => kore.choose(id, 'status')\n")
        let refused = await refusal(desk, "make_page", ["html": acting])
        XCTAssertTrue(refused.contains("“status” has no list of values"), refused)
        try desk.files.write("Projects/Atlas.md", "---\ntags: [type/project]\nstatus: Active\n---\n# Atlas\n")
        _ = try await desk.tools.run("make_page", input: ["html": acting])
        let memory = desk.memory("Pages/Quiet projects.html")
        XCTAssertTrue(memory.allows(.init(types: ["project"])))
        XCTAssertNil(memory.lets(.init(properties: ["status"]), in: .init(types: ["project"])))
    }

    func testAReadyPageIsMadeByItsNameOrReadToStartFrom() async throws {
        let desk = try desk()
        let made = try await desk.tools.run("make_page", input: ["ready": "people"])
        XCTAssertEqual(made.wrote, ["Pages/People to get back to.html"])
        let read = try await desk.tools.run("read_page", input: ["path": "people"])
        XCTAssertTrue(read.text.contains("People to get back to</h1>"))
        XCTAssertEqual(read.activity.paths, [], "it is no page of theirs")
        for input in [[:], ["ready": "nothing"], ["ready": "people", "html": html]] { _ = await refusal(desk, "make_page", input) }
        _ = await refusal(desk, "change_page", ["path": "people", "html": html])
    }

    func testAPageThatDoesNotStandIsNotKept() async throws {
        let broken = LivePageFindings(full: .init(failure: "x is not defined (line 9)"), empty: .init(failure: "x is not defined (line 9)"))
        let desk = try desk(broken)
        let words = await refusal(desk, "make_page", ["html": html])
        XCTAssertTrue(words.contains("line 9"), words)
        XCTAssertFalse(Vault.present(desk.vault.url(for: "Pages/Quiet projects.html")))
        // One that breaks a rule of the file is not even tried.
        let untried = await refusal(desk, "make_page", ["html": html + "<img src=\"https://example.com/a.png\">"])
        XCTAssertTrue(untried.contains("network") && !untried.contains("line 9"), untried)
        let unmarked = await refusal(desk, "make_page", ["html": "<h1>Report</h1>"])
        XCTAssertTrue(unmarked.contains("kore:page"), unmarked)
    }

    func testACorrectionChangesTheSamePageAndCanGoBack() async throws {
        let desk = try desk(), path = "Pages/Quiet projects.html"
        _ = try await desk.tools.run("make_page", input: ["html": html])
        let edits = [["find": "<h1>Quiet projects</h1>", "replace": "<h1>Quiet for long</h1>"]]
        let changed = try await desk.tools.run("change_page", input: ["path": path, "edits": edits])
        let next = html.replacingOccurrences(of: "<h1>Quiet projects</h1>", with: "<h1>Quiet for long</h1>")
        XCTAssertEqual(try desk.vault.read(path), next)
        XCTAssertEqual(changed.activity.summary, "Changed Quiet projects")
        XCTAssertEqual(changed.activity.changes, [NoteChange(path: path, before: html, after: next)])
        XCTAssertEqual(desk.memory(path).version(before: next), html)
    }

    func testAnEditThatMatchesNothingOrTwoPlacesChangesNothing() async throws {
        let desk = try desk(), path = "Pages/Quiet projects.html"
        _ = try await desk.tools.run("make_page", input: ["html": html])
        for find in ["not there", "projects"] {
            _ = await refusal(desk, "change_page", ["path": path, "edits": [["find": find, "replace": "x"]]])
        }
        _ = await refusal(desk, "change_page", ["path": path])
        _ = await refusal(desk, "change_page", ["path": path, "html": html])
        XCTAssertEqual(try desk.vault.read(path), html)
    }

    func testAPageChangedElsewhereMeanwhileIsNotWrittenOver() async throws {
        let path = "Pages/Quiet projects.html"
        let desk = try desk { try? "<p>from the Mac</p>".write(to: $0.url(for: path), atomically: true, encoding: .utf8) }
        try desk.files.write(path, html)
        let words = await refusal(desk, "change_page", ["path": path, "html": html + "<p>more</p>"])
        XCTAssertTrue(words.contains("read_page"), words)
        XCTAssertEqual(try desk.vault.read(path), "<p>from the Mac</p>")
    }

    func testAPageFromElsewhereStillAsksThePerson() async throws {
        let desk = try desk(), path = "Pages/Quiet projects.html"
        try desk.files.write(path, html)
        _ = try await desk.tools.run("change_page", input: ["path": path, "html": html + "<p>more</p>"])
        XCTAssertFalse(desk.memory(path).allows(.init(types: ["project"])))
    }

    func testOnlyPagesAreReadAndChanged() async throws {
        let desk = try desk()
        try desk.files.write("Pages/Report.html", "<h1>Report</h1>")
        for path in ["Pages/Report.html", "Projects/Booking flow.md", "../outside.html", "Pages/Gone.html"] {
            _ = await refusal(desk, "read_page", ["path": path])
            _ = await refusal(desk, "change_page", ["path": path, "html": html])
        }
        try desk.files.write("Pages/Quiet projects.html", html)
        for ref in ["Pages/Quiet projects.html", "Quiet projects"] {
            let read = try await desk.tools.run("read_page", input: ["path": ref])
            XCTAssertTrue(read.text.contains(html))
        }
        let guide = try await desk.tools.run("page_guide", input: [:])
        XCTAssertEqual(guide.text, "How pages work")
    }

    // MARK: In the chat

    func testAPageStandsOutOfTheStepsAndIsNoNoteOfTheReply() async throws {
        let desk = try desk(), tools = VaultTools(vault: desk.vault, allowPrivate: false, pages: desk.tools)
        var lines: [ToolActivity] = [], began: [String] = [], replies: [Bool] = []
        let events = AsyncThrowingStream<ChatEvent, Error> { out in
            Task {
                for html in ["<h1>no mark</h1>", self.html] { replies.append(await tools.answer("make_page", input: ["html": html], out).isError) }
                out.finish()
            }
        }
        for try await event in events {
            if case .activity(let line) = event { lines.append(line) }
            if case .began(let tool, _) = event { began.append(tool) }
        }
        XCTAssertEqual(replies, [true, false])
        XCTAssertEqual(began, ["make_page", "make_page"])
        XCTAssertEqual(lines.map(\.failed), [false], "a page sent back for a fix is not the person's to know")
        let search = ToolActivity(tool: "search_notes", summary: "Searched"), failed = ToolActivity(tool: "change_page", summary: "", failed: true)
        XCTAssertEqual(ActivityRuns.steps([search] + lines + [failed]), [search, failed])
        XCTAssertEqual(ActivityRuns.pages([search] + lines + [failed]), lines)
        XCTAssertEqual(ActivityRuns.changed(lines), [])
    }

    // MARK: Undo

    func testAPageHasOneCardAndItsLastCorrectionIsTheOneToUndo() {
        func line(_ tool: String, _ path: String = "Pages/Quiet.html", failed: Bool = false, undone: Bool? = nil) -> ToolActivity {
            ToolActivity(tool: tool, summary: "", paths: [path], failed: failed, undone: undone)
        }
        let made = line("make_page"), first = line("change_page"), second = line("change_page"), other = line("change_page", "Pages/People.html")
        var chat = Conversation(title: "", messages: [
            ChatMessage(role: .assistant, text: "", activity: [line("read_page"), line("make_page", failed: true), made]),
            ChatMessage(role: .assistant, text: "", activity: [first, second]),
        ])
        XCTAssertEqual(chat.pageCards, [made.id: "Pages/Quiet.html"])
        XCTAssertEqual(chat.pageUndo?.id, second.id)
        chat.messages[1].activity[1].undone = true
        XCTAssertEqual(chat.pageUndo?.id, first.id)
        // Asked about a page from elsewhere: its first correction shows it.
        chat.messages.append(ChatMessage(role: .assistant, text: "", activity: [other]))
        XCTAssertEqual(chat.pageCards[other.id], "Pages/People.html")
    }

    func testUndoPutsAPageBackExactlyOrLeavesItAlone() async throws {
        let desk = try desk(), path = "Pages/Quiet projects.html"
        let made = try await desk.tools.run("make_page", input: ["html": html])
        let changed = try await desk.tools.run("change_page", input: ["path": path, "html": html + "<p>more</p>"])
        // "Previous version" in the page's menu did it already.
        try desk.files.write(path, html)
        try ChatUndo.revert(changed.activity.changes ?? [], in: desk.vault)
        XCTAssertEqual(try desk.vault.read(path), html)
        try desk.files.write(path, html + "<p>by hand</p>")
        XCTAssertThrowsError(try ChatUndo.revert(made.activity.changes ?? [], in: desk.vault))
        XCTAssertEqual(try desk.vault.read(path), html + "<p>by hand</p>")
        try desk.files.write(path, html)
        try ChatUndo.revert(made.activity.changes ?? [], in: desk.vault)
        XCTAssertFalse(Vault.present(desk.vault.url(for: path)))
        try ChatUndo.revert(made.activity.changes ?? [], in: desk.vault)
    }
}
