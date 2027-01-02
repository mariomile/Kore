import XCTest
@testable import Kore_Native

/// What the window's tabs become when a note goes to the trash: no pane, and
/// no step of its history, still leads to it.
@MainActor
final class TrashedPagesTests: XCTestCase {
    private let next: (MacRoute) -> MacRoute? = { $0.after([Departure(path: "Notes/Gone.md")]) }
    private let note = MacRoute.note("Notes/Gone.md")

    func testThePageBeforeTakesTheNotesPlace() {
        var tab = MacTab(route: .today)
        tab.visit(.allNotes)
        tab.visit(note)
        let left = tab.turned(next)
        XCTAssertEqual(left?.route, .allNotes)
        XCTAssertEqual(left?.back, [.today])
        XCTAssertEqual(left?.id, tab.id, "it is the same tab")
    }

    func testAPageOnBothSidesOfTheNoteIsOneStep() {
        var tab = MacTab(route: .today)
        tab.visit(note)
        tab.visit(.today)
        tab.visit(.tasks)
        XCTAssertEqual(tab.turned(next)?.back, [.today])
        tab.goBack()
        XCTAssertEqual(tab.turned(next)?.back, [], "Back would lead to the page already there")
        XCTAssertEqual(tab.turned(next)?.forward, [.tasks])
    }

    func testAPaneOnTheNoteCloses() {
        var tab = MacTab(route: .tasks)
        tab.split(tab.focus, side: .right, route: note)
        let left = tab.turned(next)
        XCTAssertEqual(left?.panes.map(\.route), [.tasks])
        XCTAssertEqual(left?.isWhole, true)
    }

    func testATabOnTheNoteClosesAndTheOneInItsPlaceComesToTheFront() {
        let tabs = [MacRoute.today, note, .tasks].map(MacTab.init(route:))
        let left = OpenTabs.Snapshot(tabs: tabs, active: 1).turned(next)
        XCTAssertEqual(left, OpenTabs.Snapshot(tabs: [tabs[0], tabs[2]], active: 1))
        XCTAssertEqual(OpenTabs.Snapshot(tabs: tabs, active: 2).turned(next).active, 1, "the tab in front stays in front")
        XCTAssertEqual(OpenTabs.Snapshot(tabs: Array(tabs.prefix(2)), active: 1).turned(next).active, 0)
    }

    func testTheLastTabGivesWayToToday() {
        let left = OpenTabs.Snapshot(tabs: [MacTab(route: note)], active: 0).turned(next)
        XCTAssertEqual(left.tabs.map(\.route), [.today])
        XCTAssertEqual(left.active, 0)
    }

    func testAFoldersPagesGoWithIt() {
        XCTAssertTrue(MacRoute.folder("Notes").isAbout("Notes"))
        XCTAssertTrue(MacRoute.base("Notes/Plan.base", nil).isAbout("Notes"))
        XCTAssertTrue(MacRoute.similar("Notes/Gone.md").isAbout("Notes/Gone.md"))
        XCTAssertFalse(MacRoute.note("Notes two/Kept.md").isAbout("Notes"))
        XCTAssertFalse(MacRoute.allNotes.isAbout("Notes"))
    }

    func testUndoPutsTheTabsBackUnlessTheyChangedSince() {
        let session = MacSession()
        session.go(.allNotes)
        session.go(note)
        let before = session.tabs.snapshot
        session.leave(["Notes/Gone.md"])
        let after = session.tabs.snapshot
        XCTAssertEqual(session.route, .allNotes)
        XCTAssertEqual(session.departures, [Departure(path: "Notes/Gone.md")])

        XCTAssertTrue(session.tabs.comeBack(to: before, from: after))
        XCTAssertEqual(session.tabs.snapshot, before)

        session.leave(["Notes/Gone.md"])
        session.go(.tasks)
        XCTAssertFalse(session.tabs.comeBack(to: before, from: after))
        XCTAssertEqual(session.route, .tasks, "where you went since stays")
    }

    func testUndoRunsOnceWhicheverAsksFirst() {
        var runs = 0
        let undo = UndoOnce(named: "Move to Trash") { runs += 1 }
        undo.run()
        undo.run()
        undo.register()
        XCTAssertEqual(runs, 1)
    }

    /// A private link that is ready only after its note was trashed is not
    /// written: the note would be back, holding the link alone.
    func testALateChangeDoesNotBringATrashedNoteBack() async throws {
        let store = try store(with: ["Gone.md": "# Gone\n"])
        _ = try await store.trash(store.summary(at: "Gone.md"))
        XCTAssertFalse(FileActions.edit("Gone.md", store: store, session: MacSession()) { $0 + "late\n" })
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.vault.url(for: "Gone.md").path))
    }

    func testANoteDoesNotComeBackOverAnother() async throws {
        let store = try store(with: ["Gone.md": "# Gone\n"])
        let trashed = try await store.trash(store.summary(at: "Gone.md"))
        try "# Newer\n".write(to: store.vault.url(for: "Gone.md"), atomically: true, encoding: .utf8)
        let refused = await store.restore(trashed, to: "Gone.md")
        XCTAssertFalse(refused)
        XCTAssertEqual(try store.vault.read("Gone.md"), "# Newer\n")

        try FileManager.default.removeItem(at: store.vault.url(for: "Gone.md"))
        let back = await store.restore(trashed, to: "Gone.md")
        XCTAssertTrue(back)
        XCTAssertEqual(try store.vault.read("Gone.md"), "# Gone\n")
    }

    private func store(with files: [String: String]) throws -> VaultStore {
        let root = FileManager.default.temporaryDirectory.appending(path: "trashed-pages-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        for (name, text) in files { try text.write(to: root.appending(path: name), atomically: true, encoding: .utf8) }
        return VaultStore(vault: Vault(root: root), id: UUID().uuidString)
    }
}
