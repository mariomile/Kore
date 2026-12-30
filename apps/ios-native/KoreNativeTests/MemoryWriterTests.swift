import XCTest
@testable import Kore_Native

// The memory writer on a temp vault: each write lands in the kit's format and
// leaves a run record; secrets and exclusions refuse; private notes stay out.

final class MemoryWriterTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("memwriter-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "---\ncyber_brain: \"0.5\"\nwriters: \"direct\"\npaths:\n  system: System\n---\n# AGENTS\n".write(to: root.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    /// Noon here: the notes carry this device's day, so a moment in UTC would be the day before west of Greenwich.
    private let now = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2027, month: 1, day: 15, hour: 12))!

    private func writer(_ writers: String = "direct") throws -> MemoryWriter {
        var w = try XCTUnwrap(MemoryWriter.load(root: root))
        if writers != w.writers { w = MemoryWriter(root: root, config: w.config, writers: writers, agent: w.agent) }
        w.now = now
        return w
    }

    private func text(_ path: String) -> String { (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? "" }

    private func put(_ path: String, _ body: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try body.write(to: url, atomically: true, encoding: .utf8)
    }

    private func fails(_ expected: String, _ body: () throws -> Any) {
        XCTAssertThrowsError(try body()) { XCTAssertTrue(($0 as? MemoryWriter.Failure)?.message.contains(expected) == true, "\($0)") }
    }

    func testLoadOnlyInACyberBrainVault() throws {
        XCTAssertNotNil(MemoryWriter.load(root: root))
        try FileManager.default.removeItem(at: root.appendingPathComponent("AGENTS.md"))
        XCTAssertNil(MemoryWriter.load(root: root))
        try put("AGENTS.md", "---\nowner: x\n---\n# no brain\n")
        XCTAssertNil(MemoryWriter.load(root: root))
    }

    func testCancelledOverviewDoesNotReplaceTheNextRead() async throws {
        let vault = try XCTUnwrap(root)
        try put("System/memory/decisions/2026-12-18.md", "# Keep shortcuts")
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await MemoryStore.load(root: vault)
        }.value
        XCTAssertNil(cancelled)
        let fresh = await MemoryStore.load(root: vault)
        XCTAssertEqual(fresh?.1.decisions.first?.title, "Keep shortcuts")
    }

    func testFactFormatMatchesTheKit() {
        XCTAssertEqual(MemoryWriter.formatFact("Ada  prefers\nshort meetings", ["source": "chat", "since": "2027-01-15"]), "- Ada prefers short meetings [source: chat; since: 2027-01-15]")
        XCTAssertEqual(MemoryWriter.formatFact("x", ["was": "old", "since": "2027-01-15", "source": "s"]), "- x [source: s; since: 2027-01-15; was: old]")
        XCTAssertEqual(MemoryWriter.formatTransit(kind: "fact", text: "A", target: nil, source: "chat", since: "2027-01-15"), "- [fact] A -> ? [source: chat; since: 2027-01-15]")
        XCTAssertEqual(MemoryWriter.closeFactLine("- A [source: s; since: 2027-01-01]", until: "2027-01-15"), "- A [source: s; since: 2027-01-01; until: 2027-01-15]")
        XCTAssertNil(MemoryWriter.closeFactLine("- plain line", until: "2027-01-15"))
        XCTAssertEqual(MemoryWriter.slugify("Né Café: Plan!"), "ne-cafe-plan")
    }

    func testRememberFactWritesTheNoteAndARunRecord() throws {
        let w = try writer()
        let r = try w.remember(.fact, text: "Ada leads design", source: "chat", target: "People/Ada.md", replaces: nil, since: nil)
        XCTAssertTrue(r.summary.hasPrefix("stored fact:"))
        let note = text("People/Ada.md")
        XCTAssertTrue(note.contains("# Ada"))
        XCTAssertTrue(note.contains("- Ada leads design [source: chat; since: 2027-01-15]"))
        let run = text("System/runs/2027-01.md")
        XCTAssertTrue(run.contains("\(now.formatted(.iso8601)) kore-native remember"))
        XCTAssertTrue(run.contains("- write: People/Ada.md | (none) | - Ada leads design [source: chat; since: 2027-01-15]"))
        XCTAssertTrue(r.paths.contains("People/Ada.md"))
    }

    func testRememberReplacesAFactAndKeepsTheOldOne() throws {
        try put("People/Ada.md", "# Ada\n\n- Ada lives in Rome [source: chat; since: 2026-01-01]\n")
        _ = try writer().remember(.fact, text: "Ada lives in Milan", source: "chat", target: "People/Ada.md", replaces: "lives in Rome", since: nil)
        let note = text("People/Ada.md")
        XCTAssertTrue(note.contains("- Ada lives in Rome [source: chat; since: 2026-01-01; until: 2027-01-15]"))
        XCTAssertTrue(note.contains("- Ada lives in Milan [source: chat; since: 2027-01-15; was: Ada lives in Rome]"))
    }

    func testRememberWithoutTargetOrInInboxModeQueuesInTransit() throws {
        let r = try writer().remember(.fact, text: "Loose fact", source: "chat", target: nil, replaces: nil, since: "2027-01-02")
        XCTAssertTrue(r.summary.hasPrefix("queued fact:"))
        XCTAssertEqual(text("System/memory/inbox/kore-native/2027-01-15.md"), "# Transit 2027-01-15\n- [fact] Loose fact -> ? [source: chat; since: 2027-01-02]\n")
        _ = try writer("inbox").remember(.fact, text: "Queued", source: "chat", target: "People/Ada.md", replaces: nil, since: nil)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("People/Ada.md").path))
        XCTAssertTrue(text("System/memory/inbox/kore-native/2027-01-15.md").contains("- [fact] Queued -> People/Ada.md [source: chat; since: 2027-01-15]"))
    }

    func testSourceIsRequiredExceptForALesson() throws {
        let w = try writer()
        fails("source") { try w.remember(.fact, text: "x", source: nil, target: nil, replaces: nil, since: nil) }
        _ = try w.remember(.lesson, text: "Read before editing", source: nil, target: nil, replaces: nil, since: nil)
        XCTAssertTrue(text("System/memory/agents/kore-native.md").contains("- Read before editing [source: own work; since: 2027-01-15]"))
    }

    func testBlockWritesIdentityAndObservationAppends() throws {
        let w = try writer()
        _ = try w.remember(.block, text: "Shipping the iPhone app", source: "chat", target: "NOW", replaces: nil, since: nil)
        XCTAssertTrue(text("System/identity/NOW.md").contains("Shipping the iPhone app"))
        fails("NOW, SOUL or USER") { try w.remember(.block, text: "x", source: "chat", target: "Other", replaces: nil, since: nil) }
        _ = try w.remember(.observation, text: "Prefers bullets", source: "chat", target: nil, replaces: nil, since: nil)
        XCTAssertTrue(text("System/identity/observations.md").contains("- Prefers bullets [source: chat; since: 2027-01-15]"))
    }

    func testSecretsAndExclusionsRefuseBeforeAnyWrite() throws {
        let w = try writer()
        fails("secret") { try w.remember(.fact, text: "key sk-abcdefghijklmnopqrstuvwxyz123456", source: "chat", target: "A.md", replaces: nil, since: nil) }
        fails("secret") { try w.recordDecision(title: "T", description: "d", decision: "-----BEGIN RSA PRIVATE KEY-----", context: nil, options: nil, tradeoffs: nil) }
        try put("System/memory/exclusions.md", "---\ndescription: x\n---\n# Exclusions\n- Project Orion [since: 2026-12-01]\n")
        fails("exclusion \"Project Orion\"") { try w.remember(.fact, text: "About project orion budget", source: "chat", target: "A.md", replaces: nil, since: nil) }
        fails("exclusion") { try w.openLoop(title: "Call Project Orion", owner: nil, due: nil, resurface: nil, state: nil, context: nil, status: nil) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("A.md").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("System/runs").path))
    }

    func testAPrivateNoteIsNeverEdited() throws {
        try put("Journal.md", "---\nprivate: true\n---\n# Journal\n\nsecret topic here\n")
        let w = try writer()
        fails("private") { try w.remember(.fact, text: "x", source: "chat", target: "Journal.md", replaces: nil, since: nil) }
        fails("private") { try w.forget(text: "secret topic", target: "Journal.md", reason: nil, noExclude: false) }
        _ = try w.forget(text: "secret topic", target: nil, reason: nil, noExclude: true)
        XCTAssertTrue(text("Journal.md").contains("secret topic here"))
    }

    /// Not UTF-8, or no permission (an iCloud file not downloaded yet reads
    /// the same): it may be private, and its bytes are never a note to start.
    func testANoteThatCannotBeReadIsLeftAsItIs() throws {
        let old = "---\nprivate: true\n---\n# Diary\n\nCaf\u{e9} with Ann.\n"
        try put("Diary.md", "")
        try put("Locked.md", old)
        let diary = root.appendingPathComponent("Diary.md"), locked = root.appendingPathComponent("Locked.md")
        let bytes = try XCTUnwrap(old.data(using: .isoLatin1))
        try bytes.write(to: diary)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        let w = try writer()
        for path in ["Diary.md", "Locked.md"] {
            XCTAssertThrowsError(try w.remember(.fact, text: "Ann likes tea", source: "chat", target: path, replaces: nil, since: nil), path)
            XCTAssertThrowsError(try w.forget(text: "with Ann", target: path, reason: nil, noExclude: true), path)
        }
        _ = try w.forget(text: "with Ann", target: nil, reason: nil, noExclude: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path)
        XCTAssertEqual(try Data(contentsOf: diary), bytes)
        XCTAssertEqual(text("Locked.md"), old)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("System/runs").path), "no record of a write that was not made")
    }

    func testNothingIsStoredWhileTheExclusionsCannotBeRead() throws {
        try put("System/memory/exclusions.md", "")
        try put("Trip.md", "# Trip\n\nCall Zed\n")
        let file = root.appendingPathComponent("System/memory/exclusions.md")
        let bytes = try XCTUnwrap("# Exclusions\n- Caf\u{e9} Orion [since: 2026-12-01]\n".data(using: .isoLatin1))
        try bytes.write(to: file)
        let w = try writer()
        fails("exclusions.md can't be read") { try w.remember(.fact, text: "About Orion", source: "chat", target: "A.md", replaces: nil, since: nil) }
        fails("exclusions.md can't be read") { try w.recordDecision(title: "T", description: "d", decision: "x", context: nil, options: nil, tradeoffs: nil) }
        fails("exclusions.md can't be read") { try w.forget(text: "Zed", target: nil, reason: nil, noExclude: false) }
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(text("Trip.md"), "# Trip\n\nCall Zed\n", "never forgotten by half")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("A.md").path))
    }

    /// Stored with no record of it, a fact would be stored again by the retry.
    func testNothingIsWrittenWhileTheRunLogCannotBeRead() throws {
        try put("System/runs/2027-01.md", "")
        try put("Trip.md", "# Trip\n\nCall Zed\n")
        try put("System/memory/loops.md", "# Loops\n\n## loop-a\n- status: open\n")
        let log = root.appendingPathComponent("System/runs/2027-01.md")
        let bytes = try XCTUnwrap("# Runs Caf\u{e9}\n".data(using: .isoLatin1))
        try bytes.write(to: log)
        let files = { try FileManager.default.subpathsOfDirectory(atPath: self.root.path).sorted() }
        let before = try files(), w = try writer()
        let calls: [(String, () throws -> MemoryWriter.Written)] = [
            ("fact", { try w.remember(.fact, text: "Ada likes tea", source: "chat", target: "Trip.md", replaces: nil, since: nil) }),
            ("queued", { try w.remember(.fact, text: "Ada likes tea", source: "chat", target: nil, replaces: nil, since: nil) }),
            ("block", { try w.remember(.block, text: "Shipping", source: "chat", target: "NOW", replaces: nil, since: nil) }),
            ("lesson", { try w.remember(.lesson, text: "Ask first", source: nil, target: nil, replaces: nil, since: nil) }),
            ("forget", { try w.forget(text: "Zed", target: nil, reason: nil, noExclude: true) }),
            ("exclude", { try w.forget(text: "Nobody", target: nil, reason: nil, noExclude: false) }),
            ("open", { try w.openLoop(title: "Call", owner: nil, due: nil, resurface: nil, state: nil, context: nil, status: nil) }),
            ("update", { try w.updateLoop(id: "loop-a", state: "x", status: nil, resurface: nil, owner: nil) }),
            ("close", { try w.closeLoop(id: "loop-a", outcome: "done") }),
            ("decision", { try w.recordDecision(title: "T", description: "d", decision: "x", context: nil, options: nil, tradeoffs: nil) }),
            ("episode", { try w.logEpisode(title: "T", summary: "s", facts: [], next: [], touched: []) }),
        ]
        for (name, call) in calls {
            XCTAssertThrowsError(try call(), name) { XCTAssertTrue($0.localizedDescription.contains("2027-01.md can't be read"), "\(name): \($0.localizedDescription)") }
        }
        XCTAssertEqual(try files(), before)
        XCTAssertEqual(text("Trip.md"), "# Trip\n\nCall Zed\n")
        XCTAssertEqual(text("System/memory/loops.md"), "# Loops\n\n## loop-a\n- status: open\n")
        XCTAssertEqual(try Data(contentsOf: log), bytes)
    }

    /// Another writer makes the note private, or adds a line, as the fact is on its way.
    func testAFactMeetsTheNoteAsItIsWhenItLands() throws {
        try put("People/Ada.md", "# Ada\n")
        let vault = Vault(root: root), w = try writer(), started = expectation(description: "holds the note"), done = expectation(description: "answered")
        DispatchQueue.global().async {
            try? vault.change("People/Ada.md") { onDisk in
                started.fulfill()
                Thread.sleep(forTimeInterval: 0.2)
                return "---\nprivate: true\n---\n" + (onDisk ?? "")
            }
        }
        wait(for: [started], timeout: 5)
        DispatchQueue.global().async {
            self.fails("People/Ada.md is private") { try w.remember(.fact, text: "Ada likes tea", source: "chat", target: "People/Ada.md", replaces: nil, since: nil) }
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(text("People/Ada.md"), "---\nprivate: true\n---\n# Ada\n")
    }

    /// The whole note and its record, byte for byte, when a fact both starts a note and replaces one.
    func testTheRecordSaysEachLineOfOneWrite() throws {
        let w = try writer()
        _ = try w.remember(.block, text: "Shipping", source: "chat", target: "NOW", replaces: nil, since: nil)
        _ = try w.remember(.block, text: "Resting", source: "chat", target: "NOW", replaces: "shipping", since: nil)
        XCTAssertEqual(text("System/identity/NOW.md"), "---\ndescription: NOW\n---\n# NOW\nResting\n")
        let writes = text("System/runs/2027-01.md").components(separatedBy: "\n").filter { $0.hasPrefix("- write: ") }
        XCTAssertEqual(writes, ["- write: System/identity/NOW.md | (new file) | # NOW", "- write: System/identity/NOW.md | (none) | Shipping",
                                "- write: System/identity/NOW.md | Shipping | Resting"])
    }

    func testForgetArchivesLinesAndRecordsTheExclusion() throws {
        try put("Notes/Trip.md", "---\ntitle: Trip\n---\n# Trip\n\nBook the hotel\nCall Zed about visas\n")
        let r = try writer().forget(text: "Zed", target: nil, reason: "asked to", noExclude: false)
        XCTAssertTrue(r.summary.contains("archived 1 line"))
        XCTAssertEqual(text("Notes/Trip.md"), "---\ntitle: Trip\n---\n# Trip\n\nBook the hotel\n")
        XCTAssertTrue(text("System/archive/Notes/Trip.md").contains("Call Zed about visas"))
        XCTAssertTrue(text("System/memory/exclusions.md").contains("- Zed [reason: asked to; since: 2027-01-15]"))
        XCTAssertTrue(text("System/runs/2027-01.md").contains("kore-native forget"))
        // Said again: nothing left to do, and no second exclusion.
        let again = try writer().forget(text: "Zed", target: nil, reason: nil, noExclude: false)
        XCTAssertTrue(again.summary.hasPrefix("Nothing matched"))
        XCTAssertEqual(text("System/memory/exclusions.md").components(separatedBy: "- Zed").count, 2)
    }

    func testLoopsOpenUpdateAndClose() throws {
        let w = try writer()
        let opened = try w.openLoop(title: "Send the Atlas brief", owner: nil, due: "2027-01-20", resurface: nil, state: nil, context: "From the Friday meeting", status: nil)
        XCTAssertTrue(opened.summary.contains("loop-send-the-atlas-brief"))
        let again = try w.openLoop(title: "Send the Atlas brief", owner: "Ada", due: nil, resurface: nil, state: nil, context: nil, status: "waiting-user")
        XCTAssertTrue(again.summary.contains("loop-send-the-atlas-brief-2"))
        var loops = MemoryParse.loops(text("System/memory/loops.md"))
        XCTAssertEqual(loops.map(\.id), ["loop-send-the-atlas-brief", "loop-send-the-atlas-brief-2"])
        XCTAssertEqual(loops[0].state, "due 2027-01-20")
        XCTAssertEqual(loops[0].resurface, "2027-01-20")
        XCTAssertEqual(loops[1].status, "waiting-user")
        XCTAssertEqual(loops[1].owner, "Ada")

        _ = try w.updateLoop(id: "loop-send-the-atlas-brief", state: "draft written", status: nil, resurface: "2027-01-18", owner: nil)
        loops = MemoryParse.loops(text("System/memory/loops.md"))
        XCTAssertEqual(loops[0].state, "draft written")
        XCTAssertEqual(loops[0].resurface, "2027-01-18")

        _ = try w.closeLoop(id: "loop-send-the-atlas-brief", outcome: "sent")
        let source = text("System/memory/loops.md")
        loops = MemoryParse.loops(source)
        XCTAssertEqual(loops[0].status, "closed")
        XCTAssertEqual(loops[0].state, "closed 2027-01-15: sent")
        XCTAssertTrue(source.contains("Outcome 2027-01-15: sent"))
        XCTAssertEqual(loops[1].status, "waiting-user")
        fails("no loop") { try w.closeLoop(id: "loop-nope", outcome: "x") }
        fails("YYYY-MM-DD") { try w.openLoop(title: "T", owner: nil, due: "Friday", resurface: nil, state: nil, context: nil, status: nil) }
    }

    func testDecisionNoteInTheKitFormat() throws {
        let w = try writer()
        let r = try w.recordDecision(title: "Use SwiftUI", description: "UI toolkit for the app", decision: "SwiftUI everywhere", context: "Native rewrite", options: "UIKit, SwiftUI", tradeoffs: "Newer APIs")
        XCTAssertTrue(r.summary.contains("System/memory/decisions/2027-01-15-use-swiftui.md"))
        let note = text("System/memory/decisions/2027-01-15-use-swiftui.md")
        XCTAssertTrue(note.hasPrefix("---\ndescription: UI toolkit for the app\nstatus: accepted\ndate: 2027-01-15\n---\n# Use SwiftUI\n\n## Context\n\nNative rewrite\n"))
        XCTAssertTrue(note.contains("## Decision\n\nSwiftUI everywhere\n\n## Trade-offs\n\nNewer APIs\n"))
        _ = try w.recordDecision(title: "Use SwiftUI", description: "d", decision: "again", context: nil, options: nil, tradeoffs: nil)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("System/memory/decisions/2027-01-15-use-swiftui-2.md").path))
    }

    func testEpisodeNoteQueuesItsFactsAndLogsOneRun() throws {
        let w = try writer()
        let r = try w.logEpisode(title: "Planned the launch", summary: "Moved the launch to Friday.", facts: ["Launch is Friday -> Projects/Atlas.md", "Ada owns QA -> ?"], next: ["Send the brief"], touched: ["Projects/Atlas"])
        XCTAssertTrue(r.summary.contains("2 facts waiting for dream"))
        // The file has the local day; `date` and the hour are in UTC, as `run` writes them.
        let ended = now.formatted(.iso8601)
        let hour = ended.dropFirst(11).prefix(5).replacingOccurrences(of: ":", with: "")
        let name = "2027-01-15-\(hour)-planned-the-launch"
        let path = "System/memory/episodes/2027/01/\(name).md"
        let note = text(path)
        XCTAssertTrue(note.contains("type: episode\nagent: kore-native\ndate: \(ended.prefix(10))\n"))
        XCTAssertTrue(note.contains("touched:\n  - \"[[Atlas]]\""))
        XCTAssertTrue(note.contains("- Launch is Friday -> [[Atlas]] (waiting for dream)"))
        XCTAssertTrue(note.contains("## Next\n\n- Send the brief"))
        let transit = text("System/memory/inbox/kore-native/2027-01-15.md")
        XCTAssertTrue(transit.contains("- [fact] Launch is Friday -> Projects/Atlas.md [source: [[\(name)]]; since: 2027-01-15]"))
        XCTAssertTrue(transit.contains("- [fact] Ada owns QA -> ? [source:"))
        XCTAssertTrue(text("System/runs/2027-01.md").contains("- episode: \(path)"))
        // The memory screen reads it back as an episode.
        let episode = try XCTUnwrap(MemoryParse.episode(path: path, source: note))
        XCTAssertEqual(episode.title, "Planned the launch")
        XCTAssertEqual(episode.learned.count, 2)
        // Same minute, same title: the next suffix wins.
        _ = try w.logEpisode(title: "Planned the launch", summary: "Again.", facts: [], next: [], touched: [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(path.replacingOccurrences(of: ".md", with: "-2.md")).path))
    }

    func testEpisodeNeedsATitleAndASummary() throws {
        fails("required") { try writer().logEpisode(title: " ", summary: "x", facts: [], next: [], touched: []) }
    }

    func testRunRecordsReadBackInTheMemoryScreen() throws {
        _ = try writer().remember(.fact, text: "Ada leads design", source: "chat", target: "People/Ada.md", replaces: nil, since: nil)
        let runs = MemoryParse.runs(text("System/runs/2027-01.md"))
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(runs[0].agent, "kore-native")
        XCTAssertEqual(runs[0].skill, "remember")
        XCTAssertEqual(runs[0].writes.first?.path, "People/Ada.md")
    }
}

// The tools a model calls, over a vault: memory tools only in a cyber-brain
// vault, the rest of the tools' contract (collections, properties, web text).
final class VaultToolsMoreTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("moretools-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func put(_ path: String, _ body: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try body.write(to: url, atomically: true, encoding: .utf8)
    }

    private func names(_ tools: VaultTools) -> Set<String> { Set(tools.definitions.compactMap { $0["name"] as? String }) }

    func testMemoryToolsOnlyInACyberBrainVault() throws {
        let plain = VaultTools(vault: Vault(root: root), allowPrivate: false)
        XCTAssertFalse(names(plain).contains("remember"))
        XCTAssertTrue(names(plain).isSuperset(of: ["list_collection", "set_note_property", "read_assets", "open_web_page", "read_web_page"]))
        XCTAssertThrowsError(try plain.run("remember", input: ["text": "x", "source": "y"]))
        try put("AGENTS.md", "---\ncyber_brain: \"0.5\"\n---\n# A\n")
        let brain = VaultTools(vault: Vault(root: root), allowPrivate: false)
        XCTAssertTrue(names(brain).isSuperset(of: Set(["remember", "forget", "open_loop", "update_loop", "close_loop", "record_decision", "log_episode"])))
        XCTAssertEqual(names(brain).count, VaultTools.baseDefinitions.count + VaultTools.moreDefinitions.count + VaultTools.tagDefinitions.count + VaultTools.memoryDefinitions.count)
        let out = try brain.run("open_loop", input: ["title": "Call Ada", "due": "2027-02-01"])
        XCTAssertTrue(out.text.contains("loop-call-ada"))
        XCTAssertEqual(out.activity.tool, "open_loop")
        XCTAssertFalse(out.wrote.contains { $0.hasPrefix("System/runs/") })
        XCTAssertTrue(out.wrote.contains("System/memory/loops.md"))
    }

    func testSetNotePropertySetsAndClearsAndRefusesPrivateAndReserved() throws {
        try put("Books/Dune.md", "---\nstatus: reading\n---\n# Dune\n")
        try put("Journal.md", "---\nprivate: true\n---\n# Journal\n")
        let tools = VaultTools(vault: Vault(root: root), allowPrivate: false)
        _ = try tools.run("set_note_property", input: ["path": "Books/Dune.md", "key": "rating", "value": 5])
        _ = try tools.run("set_note_property", input: ["path": "Dune", "key": "status", "value": "done"])
        _ = try tools.run("set_note_property", input: ["path": "Dune", "key": "tags-seen", "value": ["a", "b"]])
        var text = try String(contentsOf: root.appendingPathComponent("Books/Dune.md"), encoding: .utf8)
        XCTAssertTrue(text.contains("rating: 5") && text.contains("status: done") && text.contains("  - a"))
        _ = try tools.run("set_note_property", input: ["path": "Dune", "key": "rating", "clear": true])
        text = try String(contentsOf: root.appendingPathComponent("Books/Dune.md"), encoding: .utf8)
        XCTAssertFalse(text.contains("rating"))
        XCTAssertThrowsError(try tools.run("set_note_property", input: ["path": "Journal.md", "key": "mood", "value": "x"]))
        XCTAssertThrowsError(try tools.run("set_note_property", input: ["path": "Dune", "key": "private", "value": "false"]))
        XCTAssertThrowsError(try tools.run("set_note_property", input: ["path": "Dune", "key": "status"]))
        XCTAssertTrue(VaultTools(vault: Vault(root: root), allowPrivate: true).hidden("Journal.md") == false)
    }

    func testHTMLBecomesReadableText() {
        let page = WebPages.extract("<html><head><title>Kore &amp; co</title><style>p{}</style></head><body><h1>Hello</h1><script>x()</script><p>One &lt;two&gt;</p><p>Three</p></body></html>", plain: false)
        XCTAssertEqual(page.title, "Kore & co")
        XCTAssertEqual(page.text, "Hello\nOne <two>\nThree")
    }

    func testAPagesCodeOverManyLinesIsNotItsText() {
        let page = WebPages.extract("<body><script>\nvar a = 1\n</script><!-- a\nb --><p>One  \t\u{00A0} two</p><style>\np {}\n</style></body>", plain: false)
        XCTAssertEqual(page.text, "One two")
    }

    func testAPageKeepsItsWordsBesideCodeInComments() {
        let page = WebPages.extract("<body><!-- <script src=\"old.js\"> --><p>One</p><script>a = '<!--'</script><svg/><p>Two</p><svg><title>x</title></svg></body>", plain: false)
        XCTAssertEqual(page.text, "One\nTwo")
    }

    func testWebPagesRefuseWhatKoreRefuses() {
        XCTAssertThrowsError(try WebPages.open("file:///etc/passwd"))
        XCTAssertThrowsError(try WebPages.open("ftp://example.com"))
        XCTAssertThrowsError(try WebPages.open("http://192.168.1.1/"))
        XCTAssertThrowsError(try WebPages.open("http://localhost:3000"))
    }

    func testReadAssetsRefusesAPrivateNotesAttachment() throws {
        try put("attachments/secret.txt", "hello")
        try put("Journal.md", "---\nprivate: true\n---\n# Journal\n\n![[secret.txt]]\n")
        try put("attachments/plain.txt", "hi")
        try put("Clinic.md", "---\nprivate: true\n---\n# Clinic\n\n![](assets/blood%20test.png)\n")
        try put("assets/blood test.png.kore.md", "---\nkoreAsset: true\n---\nHaemoglobin\n")
        try put("assets/plan.png.kore.md", "---\nkoreAsset: true\n---\nKitchen\n")
        for file in ["assets/blood test.png", "assets/day.txt"] { try put(file, "") }
        try put("daily/2026-05-01.md", "---\nprivate: true\n---\n![[day.txt]]\n")
        let cloud = VaultTools(vault: Vault(root: root), allowPrivate: false)
        for path in ["attachments/secret.txt", "assets/blood%20test.png", "assets/day.txt"] {
            XCTAssertTrue(try cloud.run("read_assets", input: ["paths": [path]]).text.contains("cannot be read by AI"), path)
        }
        func read(_ path: String) throws -> String { try cloud.run("read_notes", input: ["paths": [path]]).text }
        XCTAssertFalse(try read("assets/blood test.png.kore.md").contains("Haemoglobin"), "nor the text kept beside it")
        XCTAssertTrue(try read("assets/plan.png.kore.md").contains("Kitchen"))
        XCTAssertTrue(try cloud.run("read_assets", input: ["paths": ["plain.txt"]]).text.contains("Type: txt"))
        XCTAssertTrue(try cloud.run("read_assets", input: ["paths": ["../etc/hosts"]]).text.contains("No such attachment"))
        XCTAssertFalse(try VaultTools(vault: Vault(root: root), allowPrivate: true).run("read_assets", input: ["paths": ["secret.txt"]]).text.contains("cannot be read"))
    }
}
