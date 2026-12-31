import XCTest
@testable import Kore_Native

/// The notes a Worker keeps, with every version of them: a deletion and a
/// creation of one push are a move when their texts say so, and what leaves
/// with a private note is what its purge finds (apps/cloud/src/sync.ts, purge.ts).
private actor WorkerCloud: CloudNotesAPI {
    private struct Row { var text: String?; var version: Int; var seq: Int; var movedTo: String? }
    private struct Kept { let id: Int; let path: String; let text: String; let deleted: Bool; let movedTo: String? }

    private var rows: [String: Row] = [:]
    private var kept: [Kept] = []
    private var seq = 0
    private(set) var pushes: [[CloudWrite]] = []
    private var losesNextPush = false
    private var duringPush: (@Sendable () async -> Void)?

    func loseNextPush() { losesNextPush = true }
    func duringNextPush(_ happens: @escaping @Sendable () async -> Void) { duringPush = happens }

    var written: [CloudWrite] { pushes.flatMap(\.self) }
    var purged: Set<String> { Set(written.filter(\.purge).map(\.path)) }
    func source(_ path: String) -> String? { rows[path]?.text }
    /// The texts kept of the notes that were at `path`, the oldest first.
    func history(_ path: String) -> [String] { kept.filter { $0.path == path }.map(\.text) }
    /// Every text it still has of any note, now or kept.
    var texts: [String] { rows.values.compactMap(\.text) + kept.map(\.text) }

    func put(_ path: String, _ text: String?, movedTo: String? = nil) {
        seq += 1
        if let old = rows[path]?.text { kept.append(Kept(id: (kept.last?.id ?? 0) + 1, path: path, text: old, deleted: text == nil, movedTo: movedTo)) }
        rows[path] = Row(text: text, version: (rows[path]?.version ?? 0) + 1, seq: seq, movedTo: movedTo)
    }

    func changes(since: Int, limit: Int) async throws -> CloudChangePage {
        let found = rows.filter { $0.value.seq > since }.sorted { $0.value.seq < $1.value.seq }
        return CloudChangePage(changes: found.map { CloudChange(path: $0.key, source: $0.value.text, version: $0.value.version, seq: $0.value.seq, author: nil, movedTo: $0.value.movedTo) },
                               cursor: found.last?.value.seq ?? since, more: false)
    }

    func push(_ writes: [CloudWrite], confirmDeletions: Bool) async throws -> CloudPushResult {
        let happens = duringPush
        duringPush = nil
        await happens?()
        if losesNextPush { losesNextPush = false; throw URLError(.networkConnectionLost) }
        pushes.append(writes)
        let gone = writes.filter { $0.source == nil && !$0.purge }.compactMap { write in rows[write.path]?.text.map { (path: write.path, source: $0) } }
        let made = writes.filter { $0.baseVersion == 0 }.compactMap { write in write.source.map { (path: write.path, source: $0) } }
        let moves = Dictionary(uniqueKeysWithValues: SameNote.pair(gone: gone, made: made).map { ($0.from, $0.to) })
        let results = writes.map { write -> CloudWriteResult in
            let row = rows[write.path]
            if write.source == nil, row?.text == nil {
                if write.purge { purge(write.path) }
                return .ok(version: row?.version ?? 0)
            }
            guard row == nil || row?.version == write.baseVersion || (row?.text == nil && write.baseVersion == 0) else {
                return .conflict(version: row?.version ?? 0, source: row?.text)
            }
            put(write.path, write.source, movedTo: moves[write.path])
            if write.purge { purge(write.path) }
            return .ok(version: rows[write.path]?.version ?? 0)
        }
        return CloudPushResult(results: results, paused: nil)
    }

    /// purge.ts: each path the note was at, between the notes that were there before and after it.
    private func purge(_ path: String) {
        func isLeft(_ version: Kept) -> Bool {
            guard version.deleted, let next = kept.first(where: { $0.path == version.path && $0.id > version.id }) else { return false }
            return next.text != version.text
        }
        func last(_ path: String, _ matches: (Kept) -> Bool) -> Int { kept.last { $0.path == path && matches($0) }?.id ?? 0 }
        var past = [(path: path, since: last(path) { $0.movedTo != nil }, until: Int.max)]
        var next = 0
        while next < past.count {
            let at = past[next]
            next += 1
            for moved in kept where moved.movedTo == at.path && moved.id > at.since && moved.id < at.until {
                past.append((moved.path, last(moved.path) { $0.id < moved.id && ($0.movedTo != nil || isLeft($0)) }, moved.id))
            }
        }
        kept.removeAll { version in past.contains { $0.path == version.path && version.id > $0.since && version.id <= $0.until } }
    }
}

/// A device with its notes, by path, and what it remembers; its app can restart.
private final class Phone {
    let vault: Vault
    private let cloud: WorkerCloud
    private let records: URL
    private(set) var engine: CloudSyncEngine

    init(_ cloud: WorkerCloud, in temp: URL) throws {
        let folder = temp.appendingPathComponent(UUID().uuidString, isDirectory: true)
        self.cloud = cloud
        vault = Vault(root: folder.appendingPathComponent("vault", isDirectory: true))
        records = folder.appendingPathComponent("records", isDirectory: true)
        for url in [vault.root, records] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        engine = CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: records))
    }

    func restart() { engine = CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: records)) }

    /// Changes files at once; nil removes one.
    func change(_ files: [String: String?]) throws {
        for (path, source) in files {
            let url = vault.url(for: path)
            guard let source else { try FileManager.default.removeItem(at: url); continue }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(source.utf8).write(to: url)
        }
    }

    /// Changes files and sends them, nothing else.
    @discardableResult
    func save(_ files: [String: String?]) async throws -> CloudSyncEngine.Paused? {
        try change(files)
        return try await flush(Array(files.keys))
    }

    @discardableResult
    func flush(_ paths: [String]) async throws -> CloudSyncEngine.Paused? {
        await engine.localChanged(paths)
        return try await engine.flush()
    }

    @discardableResult
    func sync(background: Bool = false) async throws -> CloudSyncEngine.Paused? { try await engine.sync(background: background) }

    func source(_ path: String) -> String? { try? String(contentsOf: vault.url(for: path), encoding: .utf8) }
}

/// What a private note leaves in Kore Cloud, and what a note does that takes
/// another's name: the cases of the Mac's sync (sync-engine.test.ts) and of
/// the Worker's own (private-notes.test.ts), played on this device's engine.
final class PrivateRenameTests: XCTestCase {
    private static let secret = "---\nprivate: true\n---\n"
    private static let plan = "# Plan\n\nThe house in Turin costs less than we thought.\n\nAsk Vera about the loan.\n"
    private static let letter = "# Letter\n\nDear Ada, the train leaves at nine on Friday.\n"
    private static let recipe = "# Untitled\n\nA cup of flour, two eggs and a spoon of sugar.\n"

    private var temp: URL!
    private var cloud: WorkerCloud!
    private var phone: Phone!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("private-rename-\(UUID().uuidString)", isDirectory: true)
        try begin()
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: temp) }

    /// A new Kore Cloud, and a device with nothing.
    private func begin() throws {
        cloud = WorkerCloud()
        phone = try Phone(cloud, in: temp)
    }

    private func assertTexts(_ expected: [String], _ message: String = "", _ line: UInt = #line) async {
        let texts = await cloud.texts
        XCTAssertEqual(texts.sorted(), expected.sorted(), message, line: line)
    }

    private func assertSource(_ path: String, _ expected: String?, _ line: UInt = #line) async {
        let source = await cloud.source(path)
        XCTAssertEqual(source, expected, path, line: line)
    }

    /// Another full sync, and one after a restart, send nothing.
    private func assertSettled(_ line: UInt = #line) async throws {
        let sent = await cloud.pushes.count
        try await phone.sync()
        phone.restart()
        try await phone.sync()
        let after = await cloud.pushes.count
        XCTAssertEqual(after, sent, line: line)
    }

    // MARK: Made private and renamed before the next sync

    private static let diary = secret + "# Home\n\nplan the move\n\nand more\n"

    private func renamed() async throws {
        try begin()
        try await phone.save(["work/plan.md": "# Plan\n\nplan the move\n"])
        try phone.change(["work/plan.md": nil, "home/new.md": Self.diary])
    }

    func testRenamedAndMadePrivateLeavesWithItsHistory() async throws {
        for reports in [[["work/plan.md", "home/new.md"]], [["work/plan.md"], ["home/new.md"]], [["home/new.md"], ["work/plan.md"]]] {
            try await renamed()
            for paths in reports { try await phone.flush(paths) }
            await assertTexts([], "\(reports)")
            let written = await cloud.written
            XCTAssertEqual(written.last?.path, "work/plan.md")
            XCTAssertEqual(written.last?.purge, true)
            XCTAssertFalse(written.contains { $0.path == "home/new.md" })
            try await assertSettled()
        }
    }

    func testRenamedAndMadePrivateWhileTheAppWasClosed() async throws {
        try await renamed()
        phone.restart()
        try await phone.sync()
        await assertTexts([])
        try await assertSettled()
    }

    func testANoteThatTookTheOldNameBeforeTheNewOneWasSeenStays() async throws {
        try await renamed()
        try await phone.flush(["work/plan.md"])
        await cloud.put("work/plan.md", "# Plan\n\nanother one\n")
        try await phone.flush(["home/new.md"])
        await assertSource("work/plan.md", "# Plan\n\nanother one\n")
        XCTAssertEqual(phone.source("home/new.md"), Self.diary)
        try await phone.sync()
        XCTAssertEqual(phone.source("work/plan.md"), "# Plan\n\nanother one\n")
    }

    func testWhatWasWrittenThereMeanwhileIsTakenAlong() async throws {
        try await renamed()
        await cloud.put("work/plan.md", "# Plan\n\nplan the move\n\nfrom Grok\n")
        try await phone.flush(["work/plan.md", "home/new.md"])
        await assertTexts([])
        let kept = phone.source("home/new.md") ?? ""
        XCTAssertTrue(kept.hasPrefix(Self.secret) && kept.contains("and more") && kept.contains("from Grok"), kept)
        try await assertSettled()
    }

    /// The private note went away while the deletion was on its way: words
    /// written elsewhere meanwhile come back rather than go.
    func testWhatWasWrittenThereComesBackWhenThePrivateNoteIsGone() async throws {
        try await renamed()
        let theirs = "# Plan\n\nplan the move\n\nfrom Grok\n", diary = phone.vault.url(for: "home/new.md")
        await cloud.put("work/plan.md", theirs)
        await cloud.duringNextPush { try? FileManager.default.removeItem(at: diary) }
        try await phone.flush(["work/plan.md", "home/new.md"])
        XCTAssertEqual(phone.source("work/plan.md"), theirs)
        await assertSource("work/plan.md", theirs)
    }

    func testADeletionThatNeverArrivesGoesAgain() async throws {
        try await renamed()
        try await phone.flush(["work/plan.md"])
        await cloud.loseNextPush()
        do { try await phone.flush(["home/new.md"]); XCTFail("the loss is reported") } catch {}
        try await phone.sync()
        await assertTexts([])
    }

    // MARK: Privacy before size, and no question

    /// Deleted by another device before this one said it is private: what Kore
    /// Cloud keeps of a deleted note leaves too.
    func testMadePrivateHereAndDeletedThereLeavesNothing() async throws {
        try await phone.save(["plan.md": Self.plan])
        await cloud.put("plan.md", nil)
        try phone.change(["plan.md": Self.secret + Self.plan])
        try await phone.sync()
        await assertTexts([])
        XCTAssertEqual(phone.source("plan.md"), Self.secret + Self.plan)
        try await assertSettled()
    }

    /// Nobody told the sync that the private copy went too: a note deleted
    /// with it can still be brought back.
    func testAPrivateCopyDeletedTooTakesNothingAlong() async throws {
        try await phone.save(["plan.md": Self.plan])
        try await phone.save(["copy.md": Self.secret + Self.plan])
        try phone.change(["plan.md": nil, "copy.md": nil])
        try await phone.flush(["plan.md"])
        await assertSource("plan.md", nil)
        let history = await cloud.history("plan.md")
        XCTAssertEqual(history, [Self.plan])
    }

    func testAPrivateNoteTooLargeToShareLeaves() async throws {
        try await phone.save(["p.md": "# P\n\none\n"])
        try await phone.save(["p.md": Self.secret + "# P\n\n" + String(repeating: "one more line\n", count: 80_000)])
        await assertTexts([])
        let purged = await cloud.purged
        XCTAssertEqual(purged, ["p.md"])
    }

    func testManyNotesMadePrivateLeaveWithoutAsking() async throws {
        let paths = (0..<30).map { "\($0).md" }
        try phone.change(Dictionary(uniqueKeysWithValues: paths.map { ($0, "# \($0)\n") }))
        try await phone.sync()
        let paused = try await phone.save(Dictionary(uniqueKeysWithValues: paths.map { ($0, Self.secret + "# \($0)\n") }))
        XCTAssertNil(paused)
        await assertTexts([])
        try await assertSettled()
    }

    func testOneOfVeryManyMadePrivateAtOnceLeavesNothing() async throws {
        let paths = (0..<45).map { "diary/\($0).md" }
        try phone.change(Dictionary(uniqueKeysWithValues: paths.map { ($0, Self.plan + "\n\($0)\n") }))
        try phone.change(["keep.md": Self.recipe, "gone.md": Self.recipe])
        try await phone.sync()
        let paused = try await phone.save(Dictionary(uniqueKeysWithValues: paths.map { ($0, Self.secret + Self.plan + "\n\($0)\n") }))
        XCTAssertNil(paused)
        await assertTexts([Self.recipe, Self.recipe])
        // Nor do they count against a deletion that follows.
        let after = try await phone.save(["gone.md": nil])
        XCTAssertNil(after)
        await assertSource("gone.md", nil)
    }

    /// In a run iOS gives the app nothing is deleted there: it waits for the app.
    func testANoteMadePrivateWaitsForTheAppInTheBackground() async throws {
        try await phone.save(["plan.md": Self.plan])
        try phone.change(["plan.md": Self.recipe, "home.md": Self.secret + Self.plan])
        try await phone.sync(background: true)
        await assertTexts([Self.plan])
        try await phone.sync()
        await assertTexts([Self.recipe])
    }

    // MARK: One note or two

    private static let lines = ["The bank wants the papers by the end of May.", "- [ ] Call Vera about the second loan", "We can sell the car if the price goes up."]
    private static let three = lines.joined(separator: "\n")

    /// Whether the note `gone`, deleted, takes its history along with the private one that says `secret`.
    private func leaves(_ gone: String, _ secret: String) async throws -> Bool {
        try begin()
        try await phone.save(["gone.md": gone])
        try await phone.save(["gone.md": nil, "secret.md": Self.secret + secret])
        await assertSource("gone.md", nil)
        return await cloud.purged.contains("gone.md")
    }

    func testADeletedNoteAndAPrivateOneAreOne() async throws {
        let cases = [
            ("a line edited", Self.three, "\(Self.lines[0])\n\(Self.lines[1])\nThe car stays with us."),
            ("a task ticked", Self.three, Self.three.replacingOccurrences(of: "[ ]", with: "[x]")),
            ("links to a folder renamed with it", "- [[Old/Budget]]\n- [[Old/People|Us]]\n", "- [[New/Budget]]\n- [[New/People|Us]]\n"),
            ("no more than a few words", "# Bank\n\npin 1234", "# Bank\n\npin 1234"),
        ]
        for (name, gone, secret) in cases {
            let isOne = try await leaves(gone, secret)
            XCTAssertTrue(isOne, name)
        }
    }

    func testADeletedNoteAndAPrivateOneAreTwo() async throws {
        let cases = [
            ("headings of one template", "# A\n\n## Notes\n\n## Actions\n", "# B\n\n## Notes\n\n\(Self.lines[0])\n\n## Actions\n"),
            ("empty tasks and labels", "## Notes\n- [ ]\n- [ ]\nAttendees:\n---\n", "## Notes\n- [ ]\nAttendees:\n---\n\(Self.lines[0])\n"),
            ("questions of one template", "What went well today?\nWhat would I do again tomorrow?\nThe garden.\n", "What went well today?\nWhat would I do again tomorrow?\nThe loan.\n"),
            ("one line of three", Self.three, "\(Self.lines[0])\n"),
            ("a short line", "# Monday\n\ncall mum\n", "# Friday\n\ncall mum\n"),
            ("a quote in a longer note", Self.lines[0], "\(Self.three)\nAnd a lot more was said about all of this.\n"),
        ]
        for (name, gone, secret) in cases {
            let isOne = try await leaves(gone, secret)
            XCTAssertFalse(isOne, name)
        }
    }

    func testADeletedNoteThatNoPrivateOneHoldsWholeKeepsItsHistory() async throws {
        try await phone.save(["a.md": "# A\n\nshared line\n\nonly here\n", "empty.md": "# Empty\n"])
        try await phone.save(["secret.md": Self.secret + "# S\n\nshared line\n", "a.md": nil, "empty.md": nil])
        await assertSource("a.md", nil)
        let purged = await cloud.purged
        XCTAssertEqual(purged, [])
        await assertTexts(["# A\n\nshared line\n\nonly here\n", "# Empty\n"])
    }

    // MARK: Renames

    /// Kore Cloud ties the two by their texts, so each pair goes in one push.
    func testEachNoteRenamedGoesWithItsOldNameAndIsNeverHeld() async throws {
        let text = { (number: Int) in "# \(number)\n\nThe words that only note number \(number) has.\n" }
        for number in 0..<30 { try phone.change(["old \(number).md": text(number)]) }
        try await phone.sync()
        let before = await cloud.pushes.count
        for number in 0..<30 { try phone.change(["old \(number).md": nil, "new \(number).md": text(number)]) }
        let paused = try await phone.sync()
        XCTAssertNil(paused)
        let pushes = await cloud.pushes.dropFirst(before).map { $0.map(\.path) }
        XCTAssertEqual(pushes.joined().count, 60)
        for paths in pushes {
            XCTAssertEqual(paths.filter { $0.hasPrefix("old") }.sorted(), paths.filter { $0.hasPrefix("new") }.map { $0.replacingOccurrences(of: "new", with: "old") }.sorted())
        }
    }

    func testANewNoteAtThePathOfARenamedOneThatSomeoneChangedStays() async throws {
        let plan = "# Plan\n\nThe house in Turin costs less than we thought.\n"
        try await phone.save(["plan.md": plan])
        await cloud.put("plan.md", plan + "\nfrom Grok\n")
        try await phone.save(["trip.md": plan, "plan.md": "# Cake\n\nA cup of flour, two eggs and a spoon of sugar.\n"])
        for source in [phone.source("plan.md"), await cloud.source("plan.md")] {
            XCTAssertTrue(source?.contains("two eggs") == true && source?.contains("from Grok") == true, source ?? "gone")
        }
        await assertSource("trip.md", plan)
        try await assertSettled()
    }

    // MARK: Names taken by another note

    func testAnotherNoteTakesTheOldName() async throws {
        try await phone.save(["plan.md": Self.plan])
        try await phone.save(["plan.md": Self.recipe, "trip.md": Self.plan])
        await assertSource("plan.md", Self.recipe)
        await assertSource("trip.md", Self.plan)
        try await assertSettled()
        XCTAssertEqual(phone.source("plan.md"), Self.recipe)
        XCTAssertEqual(phone.source("trip.md"), Self.plan)
        try await phone.save(["trip.md": Self.secret + Self.plan])
        await assertTexts([Self.recipe])
    }

    func testAnotherNoteTakesTheOldNameOfOneMadePrivate() async throws {
        try await phone.save(["plan.md": Self.plan])
        try await phone.save(["plan.md": Self.recipe, "home.md": Self.secret + Self.plan])
        await assertTexts([Self.recipe])
        await assertSource("plan.md", Self.recipe)
        try await assertSettled()
    }

    func testTwoNotesSwapNames() async throws {
        try await phone.save(["a.md": Self.plan, "b.md": Self.recipe])
        try await phone.save(["a.md": Self.recipe, "b.md": Self.plan])
        await assertSource("a.md", Self.recipe)
        await assertSource("b.md", Self.plan)
        let written = await cloud.written
        XCTAssertFalse(written.contains { $0.source == nil }, "nothing is deleted on the way")
        try await assertSettled()
        XCTAssertEqual(phone.source("a.md"), Self.recipe)
        XCTAssertEqual(phone.source("b.md"), Self.plan)
    }

    /// One of the two is private now: it leaves, and the other keeps its text and its history.
    func testTwoNotesSwapNamesAndOneIsMadePrivate() async throws {
        try await phone.save(["a.md": Self.plan, "b.md": Self.recipe])
        try await phone.save(["a.md": Self.recipe, "b.md": Self.secret + Self.plan])
        await assertSource("a.md", Self.recipe)
        await assertSource("b.md", nil)
        let texts = await cloud.texts
        XCTAssertEqual(Set(texts), [Self.recipe])
        let history = await cloud.history("b.md")
        XCTAssertEqual(history, [Self.recipe])
        try await assertSettled()
    }

    func testANoteTakesTheNameOfOneJustDeleted() async throws {
        try await phone.save(["plan.md": Self.plan, "home.md": Self.recipe])
        try await phone.save(["plan.md": nil, "home.md": Self.plan])
        await assertSource("plan.md", nil)
        await assertSource("home.md", Self.plan)
        let history = await cloud.history("home.md")
        XCTAssertEqual(history, [Self.recipe], "the deleted note can still be read")
        try await assertSettled()
        XCTAssertEqual(phone.source("home.md"), Self.plan)
        phone.restart()
        try await phone.save(["home.md": nil, "trip.md": Self.secret + Self.plan])
        let texts = await cloud.texts
        XCTAssertFalse(texts.contains(Self.plan))
    }

    /// Typing in the note while the old one makes room for it: the two halves
    /// of the rename still go together.
    func testANoteTypedInWhileItTakesANameGoesWhole() async throws {
        try await phone.save(["plan.md": Self.plan, "home.md": Self.recipe])
        let engine = phone.engine
        await cloud.duringNextPush { await engine.localChanged(["home.md"]) }
        try await phone.save(["plan.md": nil, "home.md": Self.plan])
        let last = await cloud.pushes.last ?? []
        XCTAssertEqual(Set(last.map(\.path)), ["plan.md", "home.md"])
        await assertSource("plan.md", nil)
        await assertSource("home.md", Self.plan)
        try await assertSettled()
    }

    /// The deletion that makes room waits for the yes, and the note that left
    /// its old name to a private one waits with it.
    func testNothingIsTakenOfARenamedNoteWhileDeletionsWait() async throws {
        let many = Dictionary(uniqueKeysWithValues: (0..<20).map { ("n\($0).md", "Number \($0)\n") })
        try await phone.save(many.merging(["plan.md": Self.plan, "home.md": Self.recipe]) { $1 })
        let gone: [String: String?] = many.mapValues { _ in nil }
        let paused = try await phone.save(gone.merging(["home.md": Self.plan, "plan.md": Self.secret + Self.letter]) { $1 })
        guard case .outgoing(_, _, let held) = paused else { return XCTFail("\(String(describing: paused))") }
        XCTAssertTrue(held.contains("home.md"))
        for _ in 0..<2 {
            let purged = await cloud.purged
            XCTAssertEqual(purged, [])
            await assertSource("plan.md", Self.plan)
            await assertSource("home.md", Self.recipe)
            try await phone.sync()
        }
    }

    func testAPrivateNoteThatTakesAnotherNotesNameLeavesItsHistory() async throws {
        try await phone.save(["plan.md": Self.plan, "home.md": Self.recipe])
        try await phone.save(["plan.md": Self.secret + Self.recipe, "home.md": nil, "trip.md": Self.plan])
        let texts = await cloud.texts, history = await cloud.history("plan.md")
        XCTAssertEqual(Set(texts), [Self.plan])
        XCTAssertEqual(history, [Self.plan])
        await assertSource("trip.md", Self.plan)
        XCTAssertEqual(phone.source("plan.md"), Self.secret + Self.recipe)
        try await assertSettled()
    }

    func testNothingIsLeftWhereNotesTookTheNamesOfEachOther() async throws {
        try await phone.save(["1.md": Self.plan, "2.md": Self.recipe, "3.md": Self.letter])
        try await phone.save(["1.md": nil, "2.md": Self.plan, "3.md": Self.recipe, "4.md": Self.letter])
        phone.restart()
        try await phone.save(["2.md": Self.secret + Self.plan])
        var texts = await cloud.texts
        XCTAssertEqual(Set(texts), [Self.recipe, Self.letter])
        try await phone.save(["3.md": Self.secret + Self.recipe])
        texts = await cloud.texts
        XCTAssertEqual(Set(texts), [Self.letter])
    }

    // MARK: Renamed while it was public

    func testNothingIsLeftAtANameItHadAfterARestart() async throws {
        try await phone.save(["plan.md": Self.plan])
        try await phone.save(["plan.md": nil, "trip.md": Self.plan.replacingOccurrences(of: "# Plan", with: "# Trip")])
        phone.restart()
        try await phone.save(["trip.md": Self.secret + Self.plan])
        await assertTexts([])
    }

    func testNothingIsLeftAtANameItHadWhenAnotherDeviceMakesItPrivate() async throws {
        try await phone.save(["plan.md": Self.plan])
        try await phone.save(["plan.md": nil, "trip.md": Self.plan])
        let other = try Phone(cloud, in: temp)
        try await other.sync()
        try await other.save(["trip.md": Self.secret + Self.plan])
        await assertTexts([])
    }

    func testNothingIsTakenOfANoteThatOnlyHadItsFileName() async throws {
        try await phone.save(["a/Untitled.md": Self.recipe])
        try await phone.save(["a/Untitled.md": nil, "b/Untitled.md": Self.plan])
        try await phone.save(["b/Untitled.md": Self.secret + Self.plan])
        await assertTexts([Self.recipe])
        let history = await cloud.history("a/Untitled.md")
        XCTAssertEqual(history, [Self.recipe])
    }

    func testNothingIsLeftWhereAnotherNoteTookItsOldNameWhileItWasPublic() async throws {
        try await phone.save(["plan.md": Self.plan])
        try await phone.save(["plan.md": Self.recipe, "trip.md": Self.plan])
        phone.restart()
        try await phone.save(["trip.md": Self.secret + Self.plan])
        await assertTexts([Self.recipe])
    }
}

/// The rule is the Worker's own (packages/core/src/cloud/same-note.ts): what
/// JavaScript tells apart is two notes here too.
final class SameNoteTests: XCTestCase {
    private func isSame(_ now: String, _ gone: String) -> Bool { SameNote.isSame(SameNote.Text(now), as: SameNote.Text(gone)) }

    func testTextIsComparedAsItIsWritten() {
        XCTAssertTrue(isSame("Il caff\u{E8} con Vera\n", "Il caff\u{E8} con Vera\n"))
        XCTAssertFalse(isSame("Il caff\u{E8} con Vera\n", "Il caffe\u{300} con Vera\n"), "an accent's two spellings")
        XCTAssertTrue(isSame("Vera\n\u{FEFF}", "Vera\n"))
        XCTAssertFalse(isSame("Vera\u{85}", "Vera"))
    }
}
