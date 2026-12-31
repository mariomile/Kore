import XCTest
@testable import Kore_Native

/// Typing words nothing else shows leaves lists and kept tabs alone.
@MainActor
final class SaveShapeTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("shape-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        VaultIndex.forget(root)
        try FileManager.default.removeItem(at: root)
    }

    private func store(_ notes: [String: String]) async throws -> VaultStore {
        for (path, text) in notes {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        let store = VaultStore(vault: Vault(root: root), id: root.lastPathComponent)
        await store.load()
        return store
    }

    func testTypingWordsLeavesListsAlone() async throws {
        let first = "# A\n\nOpening line.\n\n"
        let store = try await store(["A.md": first, "B.md": "# B\n"])
        store.didSave(path: "A.md", text: first + String(repeating: "Words. ", count: 60))
        let seen = (store.revision, store.notesVersion)
        store.didSave(path: "A.md", text: first + String(repeating: "Words. ", count: 60) + "More")
        XCTAssertEqual(store.revision, seen.0)
        XCTAssertEqual(store.notesVersion, seen.1)
        XCTAssertEqual(store.notes.first?.path, "A.md")
    }

    /// What another device or app wrote counts the same way, and once for all.
    func testNotesFromOutsideChangeTheListsOnce() async throws {
        let store = try await store(["A.md": "# A\n", "B.md": "# B\n", "C.md": "# C\n", "daily/2026-01-02.md": "Day\n", "daily/2026-01-03.md": "Day\n"])
        func write(_ path: String, _ text: String) throws { try text.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8) }
        let text = "# New A\n\nOpening line.\n" + String(repeating: "Words. ", count: 60)
        try write("D.md", "---\ntags: [book]\n---\n# D\n")
        try write("A.md", text)
        try write("daily/2026-01-02.md", "Another day\n")
        for path in ["B.md", "daily/2026-01-03.md"] { try FileManager.default.removeItem(at: root.appendingPathComponent(path)) }
        let before = store.revision
        await store.notesChangedOnDisk(["A.md", "D.md", "daily/2026-01-02.md"], removed: ["B.md", "daily/2026-01-03.md"])
        XCTAssertEqual(store.revision, before + 1)
        XCTAssertEqual(store.notes.map(\.path), ["A.md", "D.md", "C.md"])
        XCTAssertEqual(store.notes.first?.title, "New A")
        XCTAssertEqual(store.days.map(\.path), ["daily/2026-01-02.md"])
        XCTAssertEqual(store.noteTags["D.md"], ["book"])

        try write("A.md", text + "More")
        await store.notesChangedOnDisk(["A.md"], removed: [])
        XCTAssertEqual(store.revision, before + 1, "words nothing else shows")
    }

    /// A save while a note from outside is read is never undone by it.
    func testASaveDuringAReadingFromOutsideStays() async throws {
        let store = try await store(["A.md": "# A\n"])
        let vault = store.vault
        let reading = Task { await store.notesChangedOnDisk(["A.md"], removed: []) }
        await Task.yield()
        _ = try vault.save("# Typed\n", to: "A.md", base: "# A\n")
        store.didSave(path: "A.md", text: "# Typed\n")
        await reading.value
        XCTAssertEqual(store.notes.first?.title, "Typed")
    }

    /// Nor is one of a note taken away while the others beside it are read.
    func testANoteSavedAgainAfterItWasTakenAwayStays() async throws {
        let store = try await store(["A.md": "# A\n", "B.md": "# B\n", "C.md": "# C\n"])
        for path in ["A.md", "C.md"] { try FileManager.default.removeItem(at: root.appendingPathComponent(path)) }
        let reading = Task { await store.notesChangedOnDisk(["B.md"], removed: ["A.md", "C.md"]) }
        await Task.yield()
        try "# Typed\n".write(to: root.appendingPathComponent("A.md"), atomically: true, encoding: .utf8)
        store.didSave(path: "A.md", text: "# Typed\n")
        await reading.value
        XCTAssertEqual(Set(store.notes.map(\.title)), ["Typed", "B"])
    }

    /// A note taken away may be back before the list hears it was gone: its
    /// file says whether it goes.
    func testANoteBackBeforeTheListHearsItWasGoneStays() async throws {
        let store = try await store(["A.md": "# A\n", "B.md": "# B\n", "C.md": "# C\n"])
        for path in ["A.md", "C.md"] { try FileManager.default.removeItem(at: root.appendingPathComponent(path)) }
        _ = try store.vault.save("# Typed\n", to: "A.md", base: "")
        store.didSave(path: "A.md", text: "# Typed\n")
        await store.notesChangedOnDisk([], removed: ["A.md", "C.md"])
        XCTAssertEqual(Set(store.notes.map(\.title)), ["Typed", "B"])
    }

    /// A folder put back from the trash holds notes last written long ago.
    func testANoteFromOutsideKeepsItsDateAndItsPlace() async throws {
        let store = try await store(["A.md": "# A\n", "B.md": "# B\n"])
        let old = root.appendingPathComponent("Old.md")
        try "# Old\n".write(to: old, atomically: true, encoding: .utf8)
        let then = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: then], ofItemAtPath: old.path)
        await store.notesChangedOnDisk(["Old.md"], removed: [])
        XCTAssertEqual(store.notes.last?.path, "Old.md")
        XCTAssertEqual(store.notes.last?.modified, then)
    }

    /// One note renamed on two devices is two files with one `id`: the copy
    /// alone, come with a sync, is enough for the review list to show both.
    func testACopyFromAnotherDeviceIsUpForReview() async throws {
        let store = try await store(["A.md": "---\nid: n1\n---\n# A\n"])
        try "---\nid: n1\n---\n# B\n".write(to: root.appendingPathComponent("B.md"), atomically: true, encoding: .utf8)
        await store.notesChangedOnDisk(["B.md"], removed: [])
        for _ in 0..<200 where store.duplicateIDs.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(store.duplicateIDs.first?.paths, ["A.md", "B.md"])
    }

    /// A new note may take the name of one just taken away.
    func testANewNoteWhereOneWasTakenAwayStays() async throws {
        let store = try await store(["Untitled.md": "# Old\n", "B.md": "# B\n"])
        try FileManager.default.removeItem(at: root.appendingPathComponent("Untitled.md"))
        let reading = Task { await store.notesChangedOnDisk(["B.md"], removed: ["Untitled.md"]) }
        await Task.yield()
        XCTAssertEqual(store.newNote()?.path, "Untitled.md")
        await reading.value
        XCTAssertEqual(store.notes.map(\.path).sorted(), ["B.md", "Untitled.md"])
    }

    /// Saved with the words the list already shows, it changes no list: a big
    /// batch being read must notice the save all the same.
    func testANoteSavedAsItWasDuringABigBatchStays() async throws {
        let store = try await store(["A.md": "# A\n", "B.md": "# B\n"])
        store.didSave(path: "A.md", text: "# A\n")
        try FileManager.default.removeItem(at: root.appendingPathComponent("A.md"))
        let isRead = expectation(description: "the batch is being read"), hold = DispatchSemaphore(value: 0)
        isRead.assertForOverFulfill = false
        let batch = Task {
            await store.notesChangedOnDisk(["B.md"], removed: ["A.md"]) { vault, path in
                if path == "B.md" { isRead.fulfill(); hold.wait() }
                return try vault.read(path)
            }
        }
        await fulfillment(of: [isRead], timeout: 10)
        let seen = store.notesVersion
        _ = try store.vault.save("# A\n", to: "A.md", base: "")
        store.didSave(path: "A.md", text: "# A\n")
        XCTAssertEqual(store.notesVersion, seen, "the list is as it was")
        hold.signal()
        await batch.value
        XCTAssertEqual(Set(store.notes.map(\.path)), ["A.md", "B.md"])
    }

    /// A Mac's disk finds a renamed file under its old capitals too: the old
    /// name goes from the list all the same.
    func testANoteRenamedInItsCapitalsHasOneRow() async throws {
        let store = try await store(["report.md": "# Report\n"])
        XCTAssertTrue(renameOnDisk(root.appendingPathComponent("report.md"), root.appendingPathComponent("Report.md")))
        await store.notesChangedOnDisk(["Report.md"], removed: ["report.md"])
        XCTAssertEqual(store.notes.map(\.path), ["Report.md"])
        XCTAssertTrue(renameOnDisk(root.appendingPathComponent("Report.md"), root.appendingPathComponent("report.md")))
        await store.notesChangedOnDisk(["report.md"], removed: ["Report.md"])
        XCTAssertEqual(store.notes.map(\.path), ["report.md"])
    }

    func testWhatOtherPagesShowCounts() async throws {
        let store = try await store(["A.md": "# A\n", "B.md": "# B\n"])
        var text = "# A\n\nOpening line.\n" + String(repeating: "Words. ", count: 60)
        store.didSave(path: "A.md", text: text)
        for added in ["\n- [ ] Call Ada\n", "\nSee [[B]].\n", "\n#book\n"] {
            let before = store.revision
            text += added
            store.didSave(path: "A.md", text: text)
            XCTAssertEqual(store.revision, before + 1, added)
        }
        let before = store.revision
        text = text.replacingOccurrences(of: "[ ]", with: "[x]")
        store.didSave(path: "A.md", text: text)
        XCTAssertEqual(store.revision, before + 1, "a ticked task")
        store.didSave(path: "B.md", text: "# B\n")
        XCTAssertEqual(store.notes.map(\.path), ["B.md", "A.md"])
    }

    /// A reusable collection's rules are no property, yet every note that
    /// shows it shows them: each change counts, not only the first.
    func testACollectionsRulesCount() async throws {
        func view(_ rules: String) -> String { "---\nkoreCollection: true\nkore:\n  collection:\n    version: 1\n    sources:\n      tags: [book]\n\(rules)---\n# View\n" }
        let store = try await store(["View.md": view("")])
        store.didSave(path: "View.md", text: view(""))
        for rules in ["      exclude:\n        - A.md\n", "      include:\n        - A.md\n", ""] {
            let before = store.revision
            store.didSave(path: "View.md", text: view(rules))
            XCTAssertEqual(store.revision, before + 1, rules)
        }
    }

    /// Looking at the folder again and finding nothing new redraws no list.
    func testAListingWithNoNewsLeavesListsAlone() async throws {
        let first = try await store(["A.md": "---\naliases: [Ada]\n---\n# A\n", "B.md": "# B\n", "daily/2026-01-02.md": "# Day\n"])
        let listed = (first.notes, first.days)
        XCTAssertEqual(listed.1.map(\.path), ["daily/2026-01-02.md"])
        // The next launch: the list it closed with, then the check of the folder.
        let store = VaultStore(vault: Vault(root: root), id: root.lastPathComponent)
        await store.showStored()
        _ = store.daily
        let seen = store.notesVersion, layout = store.layoutVersion
        await store.load()
        XCTAssertEqual(store.notesVersion, seen)
        XCTAssertEqual(store.layoutVersion, layout)
        XCTAssertEqual(store.notes, listed.0)
        XCTAssertEqual(store.days, listed.1)

        try "# C\n".write(to: root.appendingPathComponent("C.md"), atomically: true, encoding: .utf8)
        await store.load()
        XCTAssertGreaterThan(store.notesVersion, seen)
        XCTAssertEqual(Set(store.notes.map(\.path)), Set(listed.0.map(\.path) + ["C.md"]))
    }

    /// Only the last of two quick saves of a long note gives it its row.
    func testALongNoteTakesItsLastTitle() async throws {
        let body = String(repeating: "A line of words.\n\n", count: 2_000)
        let store = try await store(["A.md": "# A\n\n" + body, "B.md": "# B\n"])
        store.didSave(path: "A.md", text: "# First\n\n" + body)
        store.didSave(path: "A.md", text: "# Last\n\n" + body)
        XCTAssertEqual(store.notes.first?.path, "A.md", "the row moves up at once")
        for _ in 0..<200 where store.notes.first?.title != "Last" { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.notes.first?.title, "Last")
    }

    /// A note back from the trash is as it was when it left, and shows again.
    func testARestoredNoteIsBackInTheList() async throws {
        for text in ["# A\n\nOpening line.\n", "# A\n\n" + String(repeating: "A line of words.\n\n", count: 2_000)] {
            let store = try await store(["A.md": text, "B.md": "# B\n"])
            store.didSave(path: "A.md", text: text)
            let note = try XCTUnwrap(store.notes.first { $0.path == "A.md" })
            let trashed = try await store.trash(note)
            XCTAssertEqual(store.notes.map(\.path), ["B.md"])
            await store.restore(trashed, to: "A.md")
            for _ in 0..<200 where store.notes.first?.path != "A.md" { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertEqual(store.notes.map(\.path), ["A.md", "B.md"], "\(text.utf8.count) bytes")
        }
    }

    /// A day is no note of All notes, but its folder counts and lists it, and
    /// typing in it leaves the lists alone as a note does.
    func testTheDailyFolderHoldsItsDays() async throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("daily"), withIntermediateDirectories: true)
        let text = "Lunch with Ada.\n\n" + String(repeating: "Words. ", count: 60)
        let store = try await store(["A.md": "# A\n", "daily/2026-02-03.md": text, "daily/2026-02-04.md": "Rain.\n"])
        XCTAssertEqual(store.notes.map(\.path), ["A.md"])
        XCTAssertEqual(store.noteCount(in: "daily"), 2)

        store.didSave(path: "daily/2026-02-03.md", text: text)
        XCTAssertEqual(store.days.map(\.path), ["daily/2026-02-03.md", "daily/2026-02-04.md"])
        let seen = (store.revision, store.notesVersion)
        store.didSave(path: "daily/2026-02-03.md", text: text + "More")
        XCTAssertEqual(store.revision, seen.0)
        XCTAssertEqual(store.notesVersion, seen.1)

        store.didSave(path: "daily/2026-02-05.md", text: "A new day.\n")
        XCTAssertEqual(store.noteCount(in: "daily"), 3)
        XCTAssertEqual(store.notes.map(\.path), ["A.md"])

        try FileManager.default.removeItem(at: root.appendingPathComponent("daily/2026-02-04.md"))
        await store.notesChangedOnDisk([], removed: ["daily/2026-02-04.md"])
        XCTAssertEqual(store.days.map(\.path), ["daily/2026-02-05.md", "daily/2026-02-03.md"])
    }
}
