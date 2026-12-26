import XCTest
@testable import Kore_Native

final class LivePageActsTests: XCTestCase {
    private typealias Door = LivePageDoor

    private static let files = [
        "tags/type/project.md": "---\nkore: tag\nproperties:\n  - name: Status\n    key: status\n    type: status\n    options: [Active, Paused, Done]\n---\n",
        "Projects/Booking.md": "---\ntags: [type/project]\nstatus: Active\nstage: idea\n---\n# Booking\n\n- [ ] Tell Leo the price\n- [ ] Call the gym\n- [x] Old one\n",
        "Projects/Garden.md": "---\ntags: [type/project]\nstatus: Active\nstage: build\n---\n# Garden\n\n- [ ] Water it 2026-12-20 @repeat(weekly)\n",
        "Projects/Secret.md": "---\ntags: [type/project]\nprivate: true\nstage: hidden\n---\n# Secret\n\n- [ ] Tell nobody\n",
        "Notes/Other.md": "# Other\n\n- [ ] Not a project's\n",
    ]

    private func door(_ vault: PageVault, _ changes: LivePageManifest.Changes = .init(tasks: true, properties: ["status", "stage"])) -> Door {
        Door(root: vault.root, index: vault.index, reads: .init(types: ["project"]), changes: changes)
    }

    private func text(_ vault: PageVault, _ path: String) throws -> String { try Vault(root: vault.root).read(path) }

    @MainActor private func acts(_ vault: PageVault, _ door: Door) -> (LivePageActs, Told) {
        let told = Told()
        let acts = LivePageActs(vault: Vault(root: vault.root)) { vault.index.wrote([$0]) }
        acts.tell = { told.lines.append(($0, $1)) }
        acts.changed = { door.acted($0) }
        return (acts, told)
    }

    @MainActor private final class Told {
        var lines: [(words: String, undo: (@MainActor () -> Void)?)] = []
        var words: [String] { lines.map(\.words) }
        /// Presses the last line's Undo and waits for the next line or for `done`.
        func undo(until done: () throws -> Bool) async throws {
            lines.last?.undo?()
            for _ in 0..<200 where try !done() { try await Task.sleep(for: .milliseconds(10)) }
        }
    }

    // MARK: What a page may ask for

    func testAMarkSaysWhatThePageChanges() throws {
        func changes(_ json: String) throws -> LivePageManifest { try LivePageManifest(json: #"{"name":"Quiet","reads":{"types":["project"]},"changes":\#(json)}"#) }
        let manifest = try changes(#"{"tasks":true,"properties":["status"]}"#)
        XCTAssertEqual(manifest.changes, .init(tasks: true, properties: ["status"]))
        XCTAssertEqual(manifest.changesInWords, "tick tasks and change status")
        XCTAssertTrue(try LivePageManifest(json: #"{"name":"Quiet","reads":{"daily":true}}"#).changes.isEmpty)
        for wrong in ["true", #"{"tasks":"yes"}"#, #"{"properties":"status"}"#, #"{"properties":["private"]}"#, #"{"properties":["Private"]}"#, #"{"properties":["sensitivity"]}"#] { XCTAssertThrowsError(try changes(wrong), wrong) }
    }

    func testThePersonIsAskedOnceAndAgainWhenItWantsMore() {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let memory = LivePageMemory(page: "Pages/Quiet.html", in: base)
        let desk = LivePageManifest.Scope(folders: ["Projects"]), more = LivePageManifest.Scope(folders: ["Projects"], daily: true)
        XCTAssertEqual(memory.lets(.init(), in: desk), false, "a page that changes nothing asks nothing")
        XCTAssertNil(memory.lets(.init(tasks: true), in: desk))
        memory.answer(.init(tasks: true), in: desk, true)
        XCTAssertEqual(memory.lets(.init(tasks: true), in: desk), true)
        XCTAssertNil(memory.lets(.init(tasks: true, properties: ["status"]), in: desk))
        XCTAssertNil(memory.lets(.init(tasks: true), in: more), "a yes is for the notes it read then")
        memory.answer(.init(tasks: true, properties: ["status"]), in: more, false)
        XCTAssertEqual(memory.lets(.init(tasks: true), in: desk), false, "a no stands for less too")
    }

    func testAChangeOutsideTheMarkIsRefused() throws {
        let vault = try PageVault(Self.files), door = door(vault), silent = self.door(vault, .init())
        let task = try XCTUnwrap(door.tasks(.init(which: .type("project"))).items.first)
        XCTAssertThrowsError(try silent.tick(task.id, done: true)) { XCTAssertEqual($0 as? Door.Refusal, .unsaid("tasks")) }
        XCTAssertThrowsError(try silent.choice(of: "status", for: task.note)) { XCTAssertEqual($0 as? Door.Refusal, .unsaid("“status”")) }
        // An id made up for a note that is private or out of reach says no more than that.
        for path in ["Projects/Secret.md", "Notes/Other.md", "../out.md"] {
            XCTAssertThrowsError(try door.tick(#"{"note":"\#(path)","at":9,"words":" Tell nobody"}"#, done: true)) { XCTAssertEqual($0 as? Door.Refusal, .outside("this note")) }
            XCTAssertThrowsError(try door.choice(of: "status", for: path)) { XCTAssertEqual($0 as? Door.Refusal, .outside("this note")) }
        }
    }

    func testTheValuesAreTheTypesOrThoseInReach() throws {
        let vault = try PageVault(Self.files), door = door(vault)
        guard case .choose(let status) = try door.choice(of: "status", for: "Projects/Booking.md") else { return XCTFail("no choice") }
        XCTAssertEqual([status.options, [status.name, status.title, status.current ?? ""]], [["Active", "Paused", "Done"], ["Status", "Booking", "Active"]])
        // No type declares it; the private note's value is not told.
        guard case .choose(let stage) = try door.choice(of: "stage", for: "Projects/Booking.md") else { return XCTFail("no choice") }
        XCTAssertEqual(stage.options, ["build", "idea"])
    }

    // MARK: Doing it

    @MainActor func testATickLandsInItsNoteAndStaysInThePage() async throws {
        let vault = try PageVault(Self.files), door = door(vault), (acts, told) = acts(vault, door)
        let task = try XCTUnwrap(door.tasks(.init(which: .type("project"))).items.first)
        // The note grew above it while the page was open.
        try vault.write("Projects/Booking.md", try text(vault, "Projects/Booking.md").replacingOccurrences(of: "# Booking\n", with: "# Booking\n\nA new line.\n"))
        let first = await acts.run(try door.tick(task.id, done: true)), again = await acts.run(try door.tick(task.id, done: true))
        XCTAssertEqual([first, again], [true, false], "a double tap ticks once")
        XCTAssertTrue(try text(vault, "Projects/Booking.md").contains("A new line.\n\n- [x] Tell Leo the price\n- [ ] Call the gym"))
        XCTAssertEqual(told.words, ["Done in Booking"])
        let after = try door.tasks(.init(which: .type("project"))).items
        XCTAssertEqual(after.map(\.text).prefix(2), ["Tell Leo the price", "Call the gym"])
        XCTAssertEqual(after.prefix(2).map { [$0.done, $0.acted] }, [[true, true], [false, false]])
        XCTAssertEqual(try door.notes(.init(which: .type("project"))).items.map(\.acted), [true, false])
        // The page is told a moment after the note is written.
        try await told.undo { try door.tasks(.init(which: .type("project"))).items.first?.done == false }
        XCTAssertFalse(try text(vault, "Projects/Booking.md").contains("[x] Tell"))
        XCTAssertEqual(try door.notes(.init(which: .type("project"))).items.map(\.acted), [false, false])
    }

    @MainActor func testUndoKeepsWhatWasWrittenSinceAndGoesBackLastFirst() async throws {
        let vault = try PageVault(Self.files), door = door(vault), (acts, told) = acts(vault, door)
        let task = try XCTUnwrap(door.tasks(.init(which: .type("project"))).items.first)
        _ = await acts.run(try door.tick(task.id, done: true))
        acts.pick = { $0.options.last }
        let chosen = await acts.run(try door.choice(of: "status", for: "Projects/Booking.md"))
        XCTAssertTrue(chosen)
        XCTAssertEqual(told.words, ["Done in Booking", "Booking is done"])
        try vault.write("Projects/Booking.md", try text(vault, "Projects/Booking.md") + "\nWritten since.\n")
        try await told.undo { told.lines.count == 3 }
        XCTAssertEqual(told.words.last, "Done in Booking", "the one before is offered again")
        try await told.undo { try self.text(vault, "Projects/Booking.md").contains("[ ] Tell") }
        XCTAssertEqual(try text(vault, "Projects/Booking.md"), try XCTUnwrap(Self.files["Projects/Booking.md"]) + "\nWritten since.\n")
    }

    /// `stage` has no declared values: "idea" leaves with the only note that had it.
    @MainActor func testTheValueJustReplacedCanBePickedAgain() async throws {
        let vault = try PageVault(Self.files), door = door(vault), (acts, _) = acts(vault, door)
        var offered: [[String]] = []
        for value in ["build", "idea"] {
            acts.pick = { offered.append($0.options); return $0.options.first { $0 == value } }
            _ = await acts.run(try door.choice(of: "stage", for: "Projects/Booking.md"))
        }
        XCTAssertEqual(offered, [["build", "idea"], ["build", "idea"]])
        XCTAssertEqual(try text(vault, "Projects/Booking.md"), Self.files["Projects/Booking.md"])
    }

    @MainActor func testNothingIsWrittenWhenTheNoteMovedOn() async throws {
        let vault = try PageVault(Self.files), door = door(vault), (acts, told) = acts(vault, door)
        let task = try XCTUnwrap(door.tasks(.init(which: .type("project"))).items.first)
        let tick = try door.tick(task.id, done: true), choice = try door.choice(of: "status", for: "Projects/Booking.md")
        acts.pick = { $0.options.last }
        let hidden = "---\nprivate: true\ntags: [type/project]\n---\n# Booking\n\n- [ ] Tell Leo the price\n"
        try vault.write("Projects/Booking.md", hidden)
        let done = await [acts.run(tick), acts.run(choice)]
        XCTAssertEqual(done, [false, false])
        XCTAssertEqual(try text(vault, "Projects/Booking.md"), hidden)
        XCTAssertEqual(told.words, Array(repeating: "That note changed in the meantime, so nothing was done.", count: 2))
        XCTAssertNil(told.lines.last?.undo)
    }

    @MainActor func testOpeningARepeatingTaskAgainTakesItsNextOneBack() async throws {
        let vault = try PageVault(Self.files), door = door(vault), (acts, _) = acts(vault, door)
        let task = try XCTUnwrap(door.tasks(.init(which: .type("project"))).items.first { $0.title == "Garden" })
        _ = await acts.run(try door.tick(task.id, done: true))
        XCTAssertEqual(try text(vault, "Projects/Garden.md").components(separatedBy: "Water it").count, 3)
        _ = await acts.run(try door.tick(task.id, done: false))
        XCTAssertEqual(try text(vault, "Projects/Garden.md"), Self.files["Projects/Garden.md"])
    }

    @MainActor func testTwoTapsAtOnceBothLand() async throws {
        let vault = try PageVault(Self.files), door = door(vault), (acts, _) = acts(vault, door)
        let tasks = try door.tasks(.init(which: .type("project"))).items.prefix(2)
        let ticks = try tasks.map { try door.tick($0.id, done: true) }
        async let one = acts.run(ticks[0])
        async let two = acts.run(ticks[1])
        let both = await [one, two]
        XCTAssertEqual(both, [true, true])
        XCTAssertTrue(try text(vault, "Projects/Booking.md").contains("- [x] Tell Leo the price\n- [x] Call the gym"))
    }

    func testThePreviousVersionNeverReplacesAPageChangedMeanwhile() throws {
        let vault = try PageVault(["Pages/Desk.html": "<h1>Now</h1>"])
        let page = LivePageDocument(path: "Pages/Desk.html", html: "<h1>Now</h1>", kind: LivePageFile(html: ""), before: "<h1>Before</h1>")
        try vault.write(page.path, "<h1>Newer</h1>")
        XCTAssertThrowsError(try Vault(root: vault.root).bringBack(page))
        XCTAssertEqual(try text(vault, page.path), "<h1>Newer</h1>")
        try vault.write(page.path, page.html)
        try Vault(root: vault.root).bringBack(page)
        XCTAssertEqual(try text(vault, page.path), "<h1>Before</h1>")
    }
}
