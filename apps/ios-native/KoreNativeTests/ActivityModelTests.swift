import XCTest
@testable import Kore_Native

/// The Activity page's model on both apps: writes become sessions, a session
/// says what it did to each note, Undo takes it back and Put back brings it
/// back, and in every case the owner's words stay.
@MainActor
final class ActivityModelTests: XCTestCase {
    private var folder: URL!
    private var vault: Vault { Vault(root: folder.appending(path: "vault")) }
    private var source = FakeActivity()
    private var settled: [String] = []
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "activity-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: vault.root, withIntermediateDirectories: true)
        source = FakeActivity()
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func model() -> ActivityModel {
        ActivityModel(source: source, vault: vault, undone: UndoneSessions(file: folder.appending(path: "undone.json"), now: now),
                      host: .init(settle: { self.settled.append($0) }, changed: { _ in }), now: { self.now })
    }

    private func loaded() async -> ActivityModel {
        let model = model()
        await model.refresh()
        return model
    }

    private func put(_ path: String, _ text: String) throws {
        let url = vault.root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func text(_ path: String) -> String? { try? String(contentsOf: vault.root.appending(path: path), encoding: .utf8) }

    private func trash() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: vault.root.appending(path: ".trash").path)) ?? [] }

    /// `minutes` before now.
    @discardableResult
    private func wrote(_ author: ActivityAuthor, _ path: String, _ minutes: Double, _ before: String?, _ after: String?, from old: String? = nil, why: String? = nil) -> ActivityWrite {
        let id = "\(path)-\(minutes)"
        let write = ActivityWrite(id: id, moment: id, author: author, atMs: Int64((now.timeIntervalSince1970 - minutes * 60) * 1000), why: why, path: path, oldPath: old,
                                  kind: old != nil ? .renamed : before == nil ? .added : after == nil ? .deleted : .modified,
                                  texts: .kept(NoteUndo.Edit(before: before, after: after)))
        source.writes.append(write)
        return write
    }

    private let claude = ActivityAuthor.agent("Claude"), codex = ActivityAuthor.agent("Codex")

    // MARK: Sessions

    func testTwoAgentsAtWorkAtOnceKeepASessionEachAndAPauseEndsIt() async {
        wrote(claude, "A.md", 100, "a", "b")
        wrote(claude, "A.md", 40, "b", "c")
        wrote(codex, "B.md", 35, "a", "b")
        wrote(claude, "C.md", 30, nil, "c", why: "Prepared the review")
        let model = await loaded()
        XCTAssertEqual(model.sessions.map(\.author), [claude, codex, claude])
        XCTAssertEqual(model.sessions.map { $0.notes.map(\.path) }, [["C.md", "A.md"], ["B.md"], ["A.md"]])
        XCTAssertEqual(model.sessions.map { $0.title { $0 } }, ["Prepared the review", "Edited B.md", "Edited A.md"])
        XCTAssertEqual(model.agents, [claude, codex])
        model.filter = .agent(codex.key)
        XCTAssertEqual(model.sessions.map(\.author), [codex])
    }

    func testAMemoryOnlyKnownByItsMoveIsOneRenamedNote() {
        func write(_ path: String, _ version: Int, _ kind: ActivityWrite.Kind, _ atMs: Int64, to target: String? = nil) -> ActivityWrite {
            ActivityWrite(id: "\(path)@\(version)", moment: path, author: claude, atMs: atMs, why: nil, path: path, kind: kind,
                          texts: .cloud([.init(path: path, version: version)]), movedTo: target)
        }
        let writes = [write("New/A.md", 2, .modified, 60_000), write("A.md", 5, .deleted, 1_000, to: "New/A.md")].joiningMoves()
        XCTAssertEqual(writes.map(\.kind), [.renamed])
        XCTAssertEqual(writes[0].oldPath, "A.md")
        XCTAssertEqual(writes[0].texts, .cloud([.init(path: "A.md", version: 5), .init(path: "New/A.md", version: 2)]))
    }

    func testASessionCutByThePageIsReadToItsEndBeforeItIsShown() async {
        for minute in 0..<10 { wrote(claude, "\(minute).md", Double(minute) + 60, nil, "x") }
        wrote(codex, "Old.md", 500, nil, "x")
        source.pageSize = 4
        let model = await loaded()
        XCTAssertEqual(model.sessions.first?.notes.count, 10)
        if model.hasMore { await model.loadMore() }
        XCTAssertEqual(model.sessions.map(\.author), [claude, codex])
        XCTAssertFalse(model.hasMore)
    }

    func testReadingAgainPutsNewWritesInFrontAndKeepsTheOlderPages() async {
        for hour in 1...6 { wrote(claude, "\(hour).md", Double(hour) * 60, nil, "x") }
        source.pageSize = 3
        let model = await loaded()
        while model.hasMore { await model.loadMore() }
        XCTAssertEqual(model.sessions.count, 6)
        wrote(codex, "New.md", 5, nil, "x")
        await model.refresh()
        XCTAssertEqual(model.sessions.map { $0.notes[0].path }, ["New.md", "1.md", "2.md", "3.md", "4.md", "5.md", "6.md"])
        XCTAssertFalse(model.hasMore)
    }

    func testDaysNameTheAgentAtWorkAndWhatIsTooOld() async throws {
        wrote(claude, "A.md", 0.1, "a", "b")
        wrote(codex, "B.md", 91 * 24 * 60, "a", "b")
        let model = await loaded()
        XCTAssertEqual(model.days().map(\.label), ["Now", "Older than 90 days"])
        XCTAssertEqual(model.sessions.map { model.canUndo($0) }, [false, false], "not while it writes, nor without its texts")
        let old = try await model.detail(model.sessions[1])
        XCTAssertEqual(old.map(\.lines), [[]])
    }

    // MARK: Lines

    func testLinesSayWhatWasAddedTakenOutAndChangedSince() async throws {
        wrote(claude, "Plan.md", 60, "# Plan\nold\nsame\n", "# Plan\nnew\nsame\nbudget 10\n")
        try put("Plan.md", "# Plan\nnew\nsame\nbudget 12\n")
        let model = await loaded()
        let detail = try await model.detail(model.sessions[0])
        XCTAssertEqual(detail[0].lines.map(\.kind), [.removed, .added, .yours])
        XCTAssertEqual(detail[0].lines.map(\.text), ["old", "new", "budget 12"])
        XCTAssertEqual(detail[0].lines.map { $0.spoken(claude) },
                       ["removed, old", "added, new", "budget 12, Claude wrote it, you changed it"], "VoiceOver reads the mark and the words")
        XCTAssertEqual(detail[0].words, "2 lines")
    }

    // MARK: Undo and Put back

    func testUndoKeepsTheOwnersLinesAndPutBackBringsTheSessionBack() async throws {
        wrote(claude, "New.md", 61, nil, "# New\n")
        wrote(claude, "Plan.md", 60, "# Plan\nold\n", "# Plan\nnew\nbudget 10\n")
        try put("New.md", "# New\n")
        try put("Plan.md", "# Plan\nnew\nbudget 12\n")
        let model = await loaded()
        let session = model.sessions[0]
        let said = try await model.undo(session)
        XCTAssertNil(said)
        XCTAssertEqual(text("Plan.md"), "# Plan\nold\nbudget 12\n")
        XCTAssertNil(text("New.md"))
        XCTAssertEqual(Set(settled), ["New.md", "Plan.md"], "what is being typed lands first")
        XCTAssertFalse(model.canUndo(session))
        let undone = try await model.detail(session)
        XCTAssertEqual(undone.map(\.words), ["1 line stays", "in the trash"])
        XCTAssertEqual(undone[0].lines.map(\.kind), [.back, .yours])

        // He goes on writing, and the app is opened again, before Put back.
        try put("Plan.md", "# Plan\nold\nbudget 12\nmine\n")
        let later = await loaded()
        let words = await later.putBack(later.sessions[0])
        XCTAssertNil(words)
        XCTAssertEqual(text("Plan.md"), "# Plan\nnew\nbudget 12\nmine\n")
        XCTAssertEqual(text("New.md"), "# New\n")
        XCTAssertEqual(trash(), [], "the note came back out of the trash, no copy of it stays there")
        XCTAssertTrue(later.canUndo(later.sessions[0]), "and it can be undone again")
    }

    func testPutBackLeavesATrashedNoteThatWasWrittenSince() async throws {
        wrote(claude, "New.md", 60, nil, "# New\n")
        try put("New.md", "# New\n")
        let model = await loaded()
        _ = try await model.undo(model.sessions[0])
        XCTAssertEqual(trash(), ["New.md"])
        // Another note of that name takes the trashed one's place.
        try put(".trash/New.md", "mine\n")
        let said = await model.putBack(model.sessions[0])
        XCTAssertNil(said)
        XCTAssertEqual(text("New.md"), "# New\n")
        XCTAssertEqual(text(".trash/New.md"), "mine\n")
    }

    func testALineTheOwnerWroteRightUnderTheAgentsStays() async throws {
        let mine = "# Guests\n\n- Ada\n- Grace\n- Alan\n- Mum, from me\n"
        try put("Guests.md", mine)
        wrote(claude, "Guests.md", 60, "# Guests\n\n- Ada\n", "# Guests\n\n- Ada\n- Grace\n- Alan\n")
        let model = await loaded()
        let left = try await model.undo(model.sessions[0])
        XCTAssertNil(left)
        XCTAssertEqual(text("Guests.md"), "# Guests\n\n- Ada\n- Mum, from me\n")
        let again = await model.putBack(model.sessions[0])
        XCTAssertNil(again)
        XCTAssertEqual(text("Guests.md"), mine)
    }

    func testWhatTheOwnerWroteBetweenTwoWritesStays() async throws {
        wrote(claude, "A.md", 62, "one\n", "one\ntwo\n")
        wrote(claude, "A.md", 60, "one\ntwo\nmine\n", "one\ntwo\nmine\nthree\n")
        try put("A.md", "one\ntwo\nmine\nthree\n")
        let model = await loaded()
        _ = try await model.undo(model.sessions[0])
        XCTAssertEqual(text("A.md"), "one\nmine\n")
    }

    func testARenamedNoteGoesBackAndForthWithItsWords() async throws {
        wrote(claude, "Work/B.md", 60, "text\n", "text\n", from: "A.md")
        try put("Work/B.md", "text\nmine\n")
        let model = await loaded()
        let session = model.sessions[0]
        _ = try await model.undo(session)
        XCTAssertEqual(text("A.md"), "text\nmine\n")
        XCTAssertNil(text("Work/B.md"))
        XCTAssertEqual(trash(), [], "the one file moved, no copy of it is left")
        _ = await model.putBack(session)
        XCTAssertEqual(text("Work/B.md"), "text\nmine\n")
        XCTAssertNil(text("A.md"))
        XCTAssertEqual(trash(), [])
    }

    func testANoteRenamedAndWrittenGoesBackWithItsOldWords() async throws {
        wrote(claude, "Work/B.md", 60, "old\n", "new\n", from: "A.md")
        try put("Work/B.md", "new\n")
        let model = await loaded()
        let session = model.sessions[0]
        _ = try await model.undo(session)
        XCTAssertEqual(text("A.md"), "old\n")
        XCTAssertNil(text("Work/B.md"))
        _ = await model.putBack(session)
        XCTAssertEqual(text("Work/B.md"), "new\n")
        XCTAssertNil(text("A.md"))
        XCTAssertEqual(trash(), [])
    }

    func testANoteItCannotTakeBackIsNamedAndTheOthersGo() async throws {
        wrote(claude, "Made.md", 61, nil, "# Made\n")
        wrote(claude, "A.md", 60, "old\n", "new\n")
        try put("Made.md", "# Made\nmine\n")
        try put("A.md", "new\n")
        let model = await loaded()
        let said = try await model.undo(model.sessions[0])
        XCTAssertEqual(said, "“Made” was left as it is: you added to it since.")
        XCTAssertEqual(text("Made.md"), "# Made\nmine\n")
        XCTAssertEqual(text("A.md"), "old\n")
    }

    func testANoteNoLongerKeptIsNotTakenBack() async throws {
        let write = wrote(claude, "A.md", 60, "old\n", "new\n")
        source.lost = [write.id]
        try put("A.md", "new\n")
        let model = await loaded()
        let said = try await model.undo(model.sessions[0])
        XCTAssertEqual(said, "Nothing was undone. “A” was left as it is: no earlier version.")
        XCTAssertEqual(text("A.md"), "new\n")
    }
}

/// The activity in memory, a page at a time.
private final class FakeActivity: ActivitySource, @unchecked Sendable {
    var writes: [ActivityWrite] = []
    var pageSize = 100
    var lost: Set<String> = []

    func page(ofOwner: Bool, after: String?) async throws -> Page {
        let all = writes.filter { ($0.author == .owner) == ofOwner }.sorted { $0.atMs > $1.atMs }
        let start = after.flatMap(Int.init) ?? 0, end = min(start + pageSize, all.count)
        return (Array(all[start..<end]), end < all.count ? String(end) : nil)
    }

    func texts(of writes: [ActivityWrite]) async throws -> [String: NoteUndo.Edit] {
        try await KeptActivity(writes: []).texts(of: writes).filter { !lost.contains($0.key) }
    }
}
