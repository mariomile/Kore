import XCTest
@testable import Kore_Native

/// A Kore Cloud in memory: compare-and-swap writes, the mass-deletion guard,
/// and every path a device sent up.
private actor SafeCloud: CloudNotesAPI {
    struct Row { var source: String?; var version: Int; var seq: Int }
    var rows: [String: Row] = [:]
    var seq = 0
    var deleted: [String] = []
    var pushed: [String: String?] = [:]
    var purged: [String] = []
    /// Changes per feed page (the engine asks for 200).
    var pageSize = Int.max
    /// Writes the Worker refuses, by path, with its reason (sync.ts `rejectWrite`).
    var refusals: [String: String] = [:]

    /// Bytes of notes the Worker can hold at once: a larger page kills it.
    var heldBytes = Int.max

    func setPageSize(_ size: Int) { pageSize = size }
    func setHeldBytes(_ size: Int) { heldBytes = size }
    func refuse(_ path: String, _ reason: String?) { refusals[path] = reason }
    /// What happens elsewhere while a push is on its way, once.
    private var duringPush: (@Sendable () -> Void)?
    func duringNextPush(_ happens: @escaping @Sendable () -> Void) { duringPush = happens }
    /// Deletions other devices made in the guard's window.
    func deletedElsewhere(_ count: Int) { deleted += (0..<count).map { "elsewhere \($0).md" } }

    func put(_ path: String, _ source: String?) {
        seq += 1
        rows[path] = Row(source: source, version: (rows[path]?.version ?? 0) + 1, seq: seq)
    }

    func text(_ path: String) -> String? { rows[path]?.source }
    var live: [String] { rows.filter { $0.value.source != nil }.map(\.key).sorted() }

    func changes(since: Int, limit: Int) async throws -> CloudChangePage {
        let all = rows.filter { $0.value.seq > since }.sorted { $0.value.seq < $1.value.seq }
        let page = Array(all.prefix(min(limit, pageSize)))
        guard page.reduce(0, { $0 + ($1.value.source?.utf8.count ?? 0) }) <= heldBytes else {
            throw CloudError.http(500, "error code: 1101", path: "/sync/changes")
        }
        let changes = page.map { CloudChange(path: $0.key, source: $0.value.source, version: $0.value.version, seq: $0.value.seq, author: nil) }
        return CloudChangePage(changes: changes, cursor: page.last?.value.seq ?? since, more: all.count > page.count)
    }

    func push(_ writes: [CloudWrite], confirmDeletions: Bool) async throws -> CloudPushResult {
        var results: [CloudWriteResult] = []
        var held = 0
        duringPush?()
        duringPush = nil
        for write in writes {
            if let reason = refusals[write.path] {
                results.append(.rejected(reason: reason))
                continue
            }
            pushed[write.path] = write.source
            if write.purge { purged.append(write.path) }
            let row = rows[write.path]
            let current = row?.version ?? 0
            guard current == write.baseVersion || (row?.source == nil && write.baseVersion == 0) else {
                results.append(.conflict(version: current, source: row?.source))
                continue
            }
            if write.source == nil, !confirmDeletions, CloudSyncEngine.isMassDeletion(deleted.count + held + 1) {
                held += 1
                results.append(.rejected(reason: CloudClient.massDeletion))
                continue
            }
            if write.source == nil { deleted.append(write.path) }
            seq += 1
            rows[write.path] = Row(source: write.source, version: current + 1, seq: seq)
            results.append(.ok(version: current + 1))
        }
        return CloudPushResult(results: results, paused: held > 0 ? .init(deleted: held, tracked: live.count) : nil)
    }
}

/// Kore Cloud on this iPhone never loses a note (Mario, 2026-12-13: "non
/// perdere mai le note"): each test is one way the audit found to lose or
/// leak writing, and what happens now.
final class SyncSafetyTests: XCTestCase {
    private var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("safety-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp.appendingPathComponent("vault"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temp)
    }

    private var vault: Vault { Vault(root: temp.appendingPathComponent("vault", isDirectory: true)) }

    private func engine(_ cloud: SafeCloud) -> CloudSyncEngine {
        CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: temp.appendingPathComponent("state", isDirectory: true)))
    }

    private func write(_ path: String, _ text: String) throws {
        let url = vault.url(for: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func read(_ path: String) -> String? { try? String(contentsOf: vault.url(for: path), encoding: .utf8) }

    private func files(prefix: String) -> [String] {
        vault.markdownPaths().map(\.path).filter { $0.hasPrefix(prefix) }.sorted()
    }

    func testAPrivateOrOutsizedNoteStaysOnTheDevice() {
        XCTAssertTrue(CloudSyncEngine.sends("# Plan\n"))
        XCTAssertFalse(CloudSyncEngine.sends("---\nprivate: true\n---\n# Diary\n"))
        XCTAssertFalse(CloudSyncEngine.sends(String(repeating: "a", count: CloudSyncEngine.maxSourceBytes + 1)))
    }

    /// Made private here, edited on the Mac before the iPhone pushed: the
    /// private text stays and takes the Mac's edit inline, here only. No copy
    /// file, nothing private sent, and the note leaves Kore Cloud.
    func testAPrivateNoteKeepsAnEditFromKoreCloudInlineAndNeverSendsIt() async throws {
        let cloud = SafeCloud()
        try write("Plan.md", "# Plan\n\nShared.\n")
        _ = try await engine(cloud).sync()
        let secret = "---\nprivate: true\n---\n# Plan\n\nMy secret.\n"
        try write("Plan.md", secret)
        await cloud.put("Plan.md", "# Plan\n\nShared, edited on the Mac.\n")

        _ = try await engine(cloud).sync()
        let kept = try XCTUnwrap(read("Plan.md"))
        XCTAssertTrue(NoteText.isPrivate(kept))
        XCTAssertTrue(kept.contains("My secret."))
        XCTAssertTrue(kept.contains("Shared, edited on the Mac."))
        XCTAssertEqual(vault.markdownPaths().count, 1, "no conflict copy")
        let inCloud = await cloud.text("Plan.md")
        XCTAssertNil(inCloud, "a private note leaves Kore Cloud")
        let purged = await cloud.purged
        XCTAssertEqual(Set(purged), ["Plan.md"], "with its kept versions")
        let sent = await cloud.pushed
        XCTAssertFalse(sent.values.contains { $0?.contains("My secret") == true })
    }

    /// A private note here, a note of the same name from another device: the
    /// private one is never merged with it, written over, or sent.
    func testAPrivateNoteNeverMergesWithACloudNoteOfTheSameName() async throws {
        let cloud = SafeCloud()
        await cloud.put("Seed.md", "# Seed\n")
        _ = try await engine(cloud).sync() // joined: cursor past 0
        let secret = "---\nprivate: true\ntags: me\n---\n# Diary\n\nOnly here.\n"
        try write("Diary.md", secret)
        await cloud.put("Diary.md", "---\ntags: work\n---\n# Diary\n\nFrom the Mac.\n")

        _ = try await engine(cloud).sync()
        _ = try await engine(cloud).sync()
        XCTAssertEqual(read("Diary.md"), secret)
        let sent = await cloud.pushed
        XCTAssertFalse(sent.values.contains { $0?.contains("Only here") == true })
        let theirs = await cloud.text("Diary.md")
        XCTAssertEqual(theirs, "---\ntags: work\n---\n# Diary\n\nFrom the Mac.\n")
    }

    /// Two edits the merge would refuse (one holds old conflict markers):
    /// both land in the note, one after the other, and go up as one text.
    func testTextsTheMergeRefusesKeepBothInline() async throws {
        let cloud = SafeCloud()
        try write("Log.md", "# Log\n\nStart.\n")
        _ = try await engine(cloud).sync()
        let mine = "# Log\n\nStart.\n\n<<<<<<< ours\nA\n=======\nB\n>>>>>>> theirs\n"
        try write("Log.md", mine)
        await cloud.put("Log.md", "# Log\n\nStart, and the Mac's line.\n")

        _ = try await engine(cloud).sync()
        let kept = try XCTUnwrap(read("Log.md"))
        XCTAssertTrue(kept.contains("<<<<<<< ours\nA\n=======\nB\n>>>>>>> theirs"))
        XCTAssertTrue(kept.contains("Start, and the Mac's line."))
        XCTAssertEqual(vault.markdownPaths().count, 1, "no conflict copy")
        let inCloud = await cloud.text("Log.md")
        XCTAssertEqual(inCloud, kept)
    }

    /// Reconnected with a fresh record: Kore Cloud's tombstones would trash
    /// 30 notes still here. That pauses and asks; nothing moves until a yes.
    func testAFreshRecordThatWouldTrashManyNotesPausesFirst() async throws {
        let cloud = SafeCloud()
        for n in 1...30 {
            await cloud.put("Old \(n).md", "# Old \(n)\n")
            await cloud.put("Old \(n).md", nil)
        }
        for n in 1...20 { await cloud.put("Kept \(n).md", "# Kept \(n)\n") }
        for n in 1...30 { try write("Old \(n).md", "# Old \(n)\n\nStill wanted here.\n") }

        let paused = try await engine(cloud).sync()
        guard case .incoming(let deleted, _, _) = paused else { return XCTFail("expected an incoming pause, got \(String(describing: paused))") }
        XCTAssertEqual(deleted, 30)
        XCTAssertEqual(files(prefix: "Old ").count, 30)
        let none = await cloud.deleted
        XCTAssertEqual(none, [])

        _ = try await engine(cloud).sync(confirmDeletions: true)
        XCTAssertEqual(files(prefix: "Old ").count, 0)
        let trash = vault.root.appendingPathComponent(".trash")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path).filter { $0.hasPrefix("Old ") }.count, 30)
    }

    /// A change that lands while its note can't be read is applied once it
    /// can, not skipped forever behind the cursor.
    func testAChangeForAnUnreadableNoteIsAppliedLater() async throws {
        let cloud = SafeCloud()
        try write("Draft.md", "# Draft\n")
        _ = try await engine(cloud).sync()
        try Data([0xFF, 0xFE, 0xFD]).write(to: vault.url(for: "Draft.md"))
        await cloud.put("Draft.md", "# Draft\n\nFrom the Mac.\n")
        _ = try await engine(cloud).sync()
        XCTAssertNil(read("Draft.md"), "left alone while unreadable")

        try write("Draft.md", "# Draft\n")
        _ = try await engine(cloud).sync()
        XCTAssertEqual(read("Draft.md"), "# Draft\n\nFrom the Mac.\n")
    }

    /// A yes deletes exactly the notes the pause listed: 30 more that went
    /// missing after it was shown are held again, never swept along.
    func testAYesDeletesOnlyTheNotesShown() async throws {
        let cloud = SafeCloud()
        for n in 1...100 { try write("Note \(n).md", "# Note \(n)\n") }
        _ = try await engine(cloud).sync()
        for n in 1...30 { try FileManager.default.removeItem(at: vault.url(for: "Note \(n).md")) }
        let paused = try await engine(cloud).sync()
        guard case .outgoing(_, _, let shown) = paused else { return XCTFail("expected an outgoing pause") }
        XCTAssertEqual(shown.count, 30)

        for n in 31...60 { try FileManager.default.removeItem(at: vault.url(for: "Note \(n).md")) }
        let again = try await engine(cloud).sync(confirmDeletions: true)
        let deleted = await cloud.deleted
        XCTAssertEqual(Set(deleted), Set(shown))
        guard case .outgoing(_, _, let heldNow) = again else { return XCTFail("the 30 new ones pause again") }
        XCTAssertEqual(Set(heldNow), Set((31...60).map { "Note \($0).md" }))
    }

    /// The keep-both text is Kore's own, byte for byte
    /// (`mergeNoteTextKeepingBoth`, the case in sync-engine.test.ts "keeps both
    /// texts in the note when one carries conflict markers it cannot merge").
    func testKeepBothIsByteForByteKores() {
        let marked = "# N\n\n<<<<<<< ours\na\n=======\nb\n>>>>>>> theirs\n"
        XCTAssertEqual(NoteMerge.keepBoth(base: "# N\n\nbase\n", ours: "# N\n\nmine\n", theirs: marked, newer: .ours),
                       "# N\n\nmine\n\n" + marked)
        // Trailing newlines of this side become one; the newer side's properties win.
        XCTAssertEqual(NoteMerge.keepBoth(base: "", ours: "---\ntags: a\n---\nmine\n\n\n", theirs: "---\ntags: b\n---\n" + marked, newer: .theirs),
                       "---\ntags: b\n---\nmine\n\n" + marked)
        XCTAssertEqual(NoteMerge.keepBoth(base: "", ours: "mine", theirs: marked, newer: .ours), "mine\n\n" + marked)
        // A merge that works is the merge.
        XCTAssertEqual(NoteMerge.keepBoth(base: "a\nb\n", ours: "a!\nb\n", theirs: "a\nb!\n", newer: .ours), "a!\nb!\n")
    }

    /// Deletions split over feed pages are one wipe: the guard adds them up.
    func testDeletionsOverManyPagesAddUpForTheGuard() async throws {
        let cloud = SafeCloud()
        for n in 1...40 { try write("Note \(n).md", "# Note \(n)\n") }
        _ = try await engine(cloud).sync()
        for n in 1...30 { await cloud.put("Note \(n).md", nil) }
        await cloud.setPageSize(10)

        let paused = try await engine(cloud).sync()
        guard case .incoming(let deleted, let tracked, let paths) = paused else { return XCTFail("expected an incoming pause, got \(String(describing: paused))") }
        XCTAssertEqual(deleted, 30, "the whole wipe, not the page that crossed the line")
        XCTAssertEqual(tracked, 40)
        XCTAssertEqual(Set(paths), Set((1...30).map { "Note \($0).md" }), "every note it would take is listed")
        XCTAssertEqual(vault.markdownPaths().count, 40, "not one lands before the yes")
    }

    /// Deletions among edits over many pages: the edits land, no deletion
    /// does, and the pause repeats, after a restart too, until the yes.
    func testARetryWithoutAYesNeverLetsTheRestOfAWipeThrough() async throws {
        let cloud = SafeCloud()
        for n in 1...40 { try write("Note \(n).md", "# Note \(n)\n") }
        _ = try await engine(cloud).sync()
        await cloud.put("Early.md", "# Early\n")
        for n in 1...25 { await cloud.put("Note \(n).md", nil) }
        await cloud.setPageSize(10)
        for _ in 0..<3 {
            let paused = try await engine(cloud).sync()
            guard case .incoming(let deleted, _, _) = paused else { return XCTFail("expected the wipe held, got \(String(describing: paused))") }
            XCTAssertEqual(deleted, 25)
            XCTAssertEqual(read("Early.md"), "# Early\n")
            XCTAssertEqual(vault.markdownPaths().count, 41)
        }
        let done = try await engine(cloud).sync(confirmDeletions: true)
        XCTAssertNil(done)
        XCTAssertEqual(vault.markdownPaths().count, 16)
    }

    func testAFewDeletionsOverManyPagesGoThrough() async throws {
        let cloud = SafeCloud()
        for n in 1...60 { try write("Note \(n).md", "# Note \(n)\n") }
        _ = try await engine(cloud).sync()
        for n in 1...60 { await cloud.put("Note \(n).md", n % 6 == 0 ? nil : "# Note \(n)\n\nedited\n") }
        await cloud.setPageSize(10)
        let paused = try await engine(cloud).sync()
        XCTAssertNil(paused)
        XCTAssertEqual(vault.markdownPaths().count, 50)
        XCTAssertEqual(read("Note 1.md"), "# Note 1\n\nedited\n")
    }

    /// The cases of frontmatter.test.ts "keeps a note private when the rest
    /// of its frontmatter does not parse", and the plain ones.
    func testAMistakeInTheFrontmatterNeverMakesANotePublic() {
        func isPrivate(_ yaml: String) -> Bool { NoteText.isPrivate("---\n" + yaml + "\n---\n# N\n") }
        for yaml in ["title: Plan: v2\nprivate: true", "private: yes # keep it here\ntags: [a", "sensitivity: private\nfoo: [unclosed",
                     "private: false\nprivate: true", "private: 1", "private: \"on\"", "private : true", "Private: true",
                     "title: x\r\nprivate: true\r"] {
            XCTAssertTrue(isPrivate(yaml), yaml)
        }
        for yaml in ["title: Plan: v2\nprivate: false", "title: Plan: v2\n  private: true", "title: Plan: v2", "sensitivity: personal", "private:", "privately: true"] {
            XCTAssertFalse(isPrivate(yaml), yaml)
        }
        XCTAssertTrue(NoteText.isPrivate("--- \nprivate: true\n---"))
        XCTAssertFalse(NoteText.isPrivate("---\nprivate: true\n"), "never closed: it is the body")
        XCTAssertFalse(NoteText.isPrivate("# N\n---\nprivate: true\n---\n"))
    }

    /// Deleted, sent, then undone before the feed brings the deletion back.
    func testUndoingADeletionSurvivesItsOwnEcho() async throws {
        let cloud = SafeCloud()
        try write("Draft.md", "# Draft\n")
        let engine = engine(cloud)
        _ = try await engine.sync()
        try FileManager.default.removeItem(at: vault.url(for: "Draft.md"))
        await engine.localChanged(["Draft.md"])
        _ = try await engine.flush()
        let gone = await cloud.text("Draft.md")
        XCTAssertNil(gone)
        try write("Draft.md", "# Draft\n")
        _ = try await engine.sync()
        XCTAssertEqual(read("Draft.md"), "# Draft\n")
        let back = await cloud.text("Draft.md")
        XCTAssertEqual(back, "# Draft\n")
    }

    // MARK: A yes covers what was shown; a refusal is never dropped

    /// A yes to an incoming wipe is a yes to the notes listed, no more: more
    /// deletions that arrive before it pause again, with the new list, and
    /// nothing lands until that one is answered too.
    func testAYesToAnIncomingWipeTakesOnlyTheNotesShown() async throws {
        let cloud = SafeCloud()
        for n in 1...60 { try write("Note \(n).md", "# Note \(n)\n") }
        _ = try await engine(cloud).sync()
        for n in 1...25 { await cloud.put("Note \(n).md", nil) }
        guard case .incoming(_, _, let shown) = try await engine(cloud).sync() else { return XCTFail("the wipe is held") }
        XCTAssertEqual(Set(shown), Set((1...25).map { "Note \($0).md" }))

        for n in 26...50 { await cloud.put("Note \(n).md", nil) }
        let again = try await engine(cloud).sync(confirmDeletions: true)
        guard case .incoming(let deleted, _, let listed) = again else { return XCTFail("25 more than shown: asked again, got \(String(describing: again))") }
        XCTAssertEqual(deleted, 50)
        XCTAssertEqual(Set(listed), Set((1...50).map { "Note \($0).md" }))
        XCTAssertEqual(vault.markdownPaths().count, 60, "nothing lands on a yes to fewer notes")

        let done = try await engine(cloud).sync(confirmDeletions: true)
        XCTAssertNil(done)
        XCTAssertEqual(vault.markdownPaths().count, 10)
    }

    /// A poll can grow the pause between what the screen showed and the
    /// yes: the yes covers only the notes on screen, so nothing lands and
    /// the bigger list is asked again.
    func testAYesCoversTheNotesOnScreenNotAPauseThatGrewSince() async throws {
        let cloud = SafeCloud()
        for n in 1...60 { try write("Note \(n).md", "# Note \(n)\n") }
        _ = try await engine(cloud).sync()
        for n in 1...25 { await cloud.put("Note \(n).md", nil) }
        guard case .incoming(_, _, let onScreen) = try await engine(cloud).sync() else { return XCTFail("the wipe is held") }
        for n in 26...30 { await cloud.put("Note \(n).md", nil) }
        guard case .incoming(30, _, _) = try await engine(cloud).sync() else { return XCTFail("the poll holds all 30") }

        let after = try await engine(cloud).sync(confirmDeletions: true, shown: Set(onScreen))
        guard case .incoming(30, _, _) = after else { return XCTFail("asked again for the 30, got \(String(describing: after))") }
        XCTAssertEqual(vault.markdownPaths().count, 60)
    }

    /// The same yes still lands when what comes in is what was shown.
    func testAYesToTheWipeShownLandsItAfterARelaunch() async throws {
        let cloud = SafeCloud()
        for n in 1...30 { try write("Note \(n).md", "# Note \(n)\n") }
        _ = try await engine(cloud).sync()
        for n in 1...20 { await cloud.put("Note \(n).md", nil) }
        guard case .incoming = try await engine(cloud).sync() else { return XCTFail("the wipe is held") }
        let done = try await engine(cloud).sync(confirmDeletions: true)
        XCTAssertNil(done)
        XCTAssertEqual(vault.markdownPaths().count, 10)
    }

    /// Kore Cloud holding deletions batch after batch: the pause lists every
    /// note it held, so the yes covers all of them in one go.
    func testAnOutgoingPauseListsEveryNoteKoreCloudHeld() async throws {
        let cloud = SafeCloud()
        for n in 1...40 { try write("Note \(n).md", "# Note \(n)\n") }
        _ = try await engine(cloud).sync()
        await cloud.deletedElsewhere(15)
        for n in 1...12 { try FileManager.default.removeItem(at: vault.url(for: "Note \(n).md")) }
        let paused = try await engine(cloud).sync()
        guard case .outgoing(_, _, let held) = paused else { return XCTFail("Kore Cloud holds the rest, got \(String(describing: paused))") }
        let gone = await cloud.deleted.filter { $0.hasPrefix("Note ") }
        XCTAssertEqual(Set(held), Set((1...12).map { "Note \($0).md" }).subtracting(gone), "every held note, not the last batch's")
        XCTAssertGreaterThan(held.count, CloudClient.pushBatch)

        let done = try await engine(cloud).sync(confirmDeletions: true)
        XCTAssertNil(done)
        let all = await cloud.deleted.filter { $0.hasPrefix("Note ") }
        XCTAssertEqual(Set(all), Set((1...12).map { "Note \($0).md" }))
    }

    /// Kore Cloud refusing a note (its own reason) leaves it waiting here,
    /// listed with the reason, after a relaunch too, and the next full sync
    /// sends it again: once Kore Cloud takes it, the list is empty.
    func testANoteKoreCloudRefusesStaysListedAndGoesUpLater() async throws {
        let cloud = SafeCloud()
        try write("Kept.md", "# Kept\n")
        try write("Big.md", "# Big\n")
        await cloud.refuse("Big.md", "larger than Kore Cloud stores (1 MB)")
        _ = try await engine(cloud).sync()
        let none = await cloud.text("Big.md")
        XCTAssertNil(none)
        let kept = await cloud.text("Kept.md")
        XCTAssertEqual(kept, "# Kept\n")
        let relaunched = engine(cloud)
        let refused = await relaunched.refused
        XCTAssertEqual(refused, ["Big.md": "larger than Kore Cloud stores (1 MB)"])

        await cloud.refuse("Big.md", nil)
        _ = try await relaunched.sync()
        let up = await cloud.text("Big.md")
        XCTAssertEqual(up, "# Big\n")
        let cleared = await relaunched.refused
        XCTAssertEqual(cleared, [:])
    }

    /// A note past Kore Cloud's 1 MB never leaves this iPhone, and it is
    /// listed with the Worker's own reason, not skipped in silence. Cut
    /// back under the cap, it goes up and leaves the list.
    func testANoteTooBigForKoreCloudIsListedThenGoesUpWhenSmaller() async throws {
        let cloud = SafeCloud()
        try write("Huge.md", "# Huge\n" + String(repeating: "a", count: CloudSyncEngine.maxSourceBytes))
        let engine = engine(cloud)
        _ = try await engine.sync()
        let none = await cloud.text("Huge.md")
        XCTAssertNil(none)
        let listed = await engine.refused
        XCTAssertEqual(listed, ["Huge.md": "larger than Kore Cloud stores (1 MB)"])

        try write("Huge.md", "# Huge\n")
        await engine.localChanged(["Huge.md"])
        _ = try await engine.sync()
        let up = await cloud.text("Huge.md")
        XCTAssertEqual(up, "# Huge\n")
        let cleared = await engine.refused
        XCTAssertEqual(cleared, [:])
    }

    /// A refused note that is then deleted here, before it ever went up,
    /// leaves the list: there is nothing left to send.
    func testARefusedNoteDeletedHereLeavesTheList() async throws {
        let cloud = SafeCloud()
        try write("Odd.md", "# Odd\n")
        await cloud.refuse("Odd.md", "private notes never enter Kore Cloud")
        let engine = engine(cloud)
        _ = try await engine.sync()
        try FileManager.default.removeItem(at: vault.url(for: "Odd.md"))
        _ = try await engine.sync()
        let refused = await engine.refused
        XCTAssertEqual(refused, [:])
    }

    /// Deletions held but not on screen at the yes stay held, however few:
    /// they are asked in their turn, never sent along.
    func testAYesLeavesTheHeldDeletionsNotOnScreenWaiting() async throws {
        let cloud = SafeCloud()
        for n in 1...100 { try write("Note \(n).md", "# Note \(n)\n") }
        _ = try await engine(cloud).sync()
        for n in 1...25 { try FileManager.default.removeItem(at: vault.url(for: "Note \(n).md")) }
        guard case .outgoing(_, _, let onScreen) = try await engine(cloud).sync() else { return XCTFail("the 25 are held") }
        for n in 26...30 { try FileManager.default.removeItem(at: vault.url(for: "Note \(n).md")) }
        guard case .outgoing(30, _, _) = try await engine(cloud).sync() else { return XCTFail("a poll holds all 30") }

        let after = try await engine(cloud).sync(confirmDeletions: true, shown: Set(onScreen))
        guard case .outgoing(_, _, let waiting) = after else { return XCTFail("the 5 wait, got \(String(describing: after))") }
        XCTAssertEqual(Set(waiting), Set((26...30).map { "Note \($0).md" }))
        let deleted = await cloud.deleted
        XCTAssertEqual(Set(deleted), Set(onScreen))
        let sent = await cloud.pushed.filter { $0.value == .some(nil) }.map(\.key)
        XCTAssertEqual(Set(sent), Set(onScreen), "held on this device, not only by Kore Cloud's own guard")
    }

    /// Made private and grown past 1 MB: its size never keeps the shared text in Kore Cloud.
    func testANoteMadePrivateLeavesKoreCloudWhateverItsSize() async throws {
        let cloud = SafeCloud()
        try write("Diary.md", "# Diary\n")
        _ = try await engine(cloud).sync()
        try write("Diary.md", "---\nprivate: true\n---\n# Diary\n" + String(repeating: "a", count: CloudSyncEngine.maxSourceBytes))
        let engine = engine(cloud)
        _ = try await engine.sync()
        let purged = await cloud.purged
        XCTAssertEqual(purged, ["Diary.md"])
        let refused = await engine.refused
        XCTAssertEqual(refused, [:], "a private note is not waiting for Kore Cloud")
    }

    /// A note new here takes the name of one another device made and deleted:
    /// it is not the one deleted, so it stays and goes up.
    func testANewNoteOutlivesTheDeletionOfAnotherOfItsName() async throws {
        let cloud = SafeCloud()
        await cloud.put("Seed.md", "# Seed\n")
        _ = try await engine(cloud).sync() // joined
        await cloud.put("Untitled.md", "# Theirs\n")
        await cloud.put("Untitled.md", nil)
        try write("Untitled.md", "# Mine\n")
        _ = try await engine(cloud).sync()
        XCTAssertEqual(read("Untitled.md"), "# Mine\n")
        let up = await cloud.text("Untitled.md")
        XCTAssertEqual(up, "# Mine\n")
    }

    /// A page of long notes kills the Worker: the engine asks for fewer.
    func testAPageTooLargeForTheWorkerIsAskedInSmallerOnes() async throws {
        let cloud = SafeCloud()
        for n in 1...30 { await cloud.put("Long \(n).md", "# Long \(n)\n" + String(repeating: "word ", count: 200)) }
        await cloud.setHeldBytes(2500)
        _ = try await engine(cloud).sync()
        XCTAssertEqual(vault.markdownPaths().count, 30)
    }

    /// The first pull goes on after the app closes mid-way: an old copy of a
    /// deleted note on a later page still leaves, as on the first one.
    func testAFirstPullCutShortStillJoins() async throws {
        let cloud = SafeCloud()
        await cloud.put("Seed.md", "# Seed\n")
        await cloud.put("Old.md", "# Old\n")
        await cloud.put("Old.md", nil)
        try write("Old.md", "# Old\n")
        let folder = temp.appendingPathComponent("state", isDirectory: true)
        let state = CloudSyncState(folder: folder)
        state.joining = true
        state.setCursor(1)
        state.save()
        _ = try await engine(cloud).sync()
        XCTAssertNil(read("Old.md"))
        XCTAssertFalse(CloudSyncState(folder: folder).joining)
    }

    /// Kore Cloud answers with another device's text while the file here can
    /// no longer be read: the file is left as it is, never written over.
    func testAConflictNeverWritesOverAFileThatCannotBeRead() async throws {
        let cloud = SafeCloud()
        try write("Draft.md", "# Draft\n")
        let engine = engine(cloud)
        _ = try await engine.sync()
        try write("Draft.md", "# Draft\n\nMine.\n")
        await engine.localChanged(["Draft.md"])
        await cloud.put("Draft.md", "# Draft\n\nTheirs.\n")
        let bytes = Data([0xFF, 0xFE, 0xFD]), file = vault.url(for: "Draft.md")
        await cloud.duringNextPush { try? bytes.write(to: file) }
        _ = try await engine.flush()
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    /// A note that isn't UTF-8 stays here and is listed, with words a person can use.
    func testANoteThatIsNotTextIsListed() async throws {
        let cloud = SafeCloud()
        try Data([0x23, 0x20, 0xE8, 0x0A]).write(to: vault.url(for: "Latin.md"))
        let engine = engine(cloud)
        _ = try await engine.sync()
        let listed = await engine.refused
        XCTAssertEqual(listed, ["Latin.md": CloudSyncEngine.notText])
        XCTAssertTrue(CloudRefusal.words(CloudSyncEngine.notText).contains("UTF-8"))
        try write("Latin.md", "# è\n")
        _ = try await engine.sync()
        let cleared = await engine.refused
        XCTAssertEqual(cleared, [:])
    }

    func testKoreCloudHearsWhichAppSyncs() {
        #if os(macOS)
        XCTAssertEqual(CloudClient.clientName, "kore-native-mac")
        #else
        XCTAssertEqual(CloudClient.clientName, "kore-native")
        #endif
    }
}
