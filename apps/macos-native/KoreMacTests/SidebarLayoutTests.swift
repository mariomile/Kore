import XCTest
@testable import Kore_Native

/// The sidebar's arrangement (`sidebarNav`, `sidebarSections` and
/// `hiddenSidebarItems` in packages/core/src/settings/schema-editor.ts).
final class SidebarLayoutTests: XCTestCase {
    func testAFreshInstallStacksAsTauriWithTheLibraryHidden() {
        let layout = SidebarLayout()
        XCTAssertEqual(layout.pages.map(\.rawValue), ["daily", "allNotes", "tasks", "chat", "graph", "canvases", "memory", "livePages", "bases", "insights", "activity", "browser"])
        XCTAssertEqual(layout.shownPages.map(\.rawValue), ["daily", "allNotes", "tasks", "chat", "graph", "canvases", "memory"], "the others wait in the •••")
        XCTAssertEqual(layout.sections.map(\.rawValue), ["pinned", "folders", "types", "tags", "library"])
        XCTAssertEqual(layout.hidden, [.section(.library)])
    }

    /// Tauri's own order comes over as it is; Canvases, which Tauri has no
    /// button for, lands before the page that follows it by default.
    func testAStoredOrderKeepsItsPlacesAndTakesInWhatItDoesNotName() {
        let layout = SidebarLayout(pages: ["chat", "memory", "daily", "chat", "newNote"], sections: ["tags", "pinned"], hidden: ["graph", "types", "gone", "graph"])
        XCTAssertEqual(layout.pages, [.allNotes, .tasks, .chat, .graph, .canvases, .memory, .daily, .livePages, .bases, .insights, .activity, .browser])
        XCTAssertEqual(layout.shownPages, [.allNotes, .tasks, .chat, .canvases, .memory, .daily], "a row arranged before stays as it was")
        XCTAssertEqual(layout.sections, [.folders, .types, .tags, .pinned, .library])
        XCTAssertEqual(layout.hidden, [.page(.graph), .section(.types)])
    }

    func testAnEmptyHiddenListIsAChoiceNotAFreshInstall() {
        XCTAssertEqual(SidebarLayout(pages: nil, sections: nil, hidden: []).hidden, [])
    }

    func testAStepSkipsWhatIsNotOnScreen() {
        var layout = SidebarLayout()
        // Folders is hidden, so Types steps straight over Pinned.
        layout.step(.types, by: -1, among: [.pinned, .types, .tags])
        XCTAssertEqual(layout.sections, [.types, .folders, .pinned, .tags, .library])
        // Nowhere to go: nothing moves.
        layout.step(.types, by: -1, among: [.pinned, .types, .tags])
        XCTAssertEqual(layout.sections, [.types, .folders, .pinned, .tags, .library])
        layout.step(.daily, by: 1, among: [.daily, .tasks])
        XCTAssertEqual(layout.pages.prefix(3), [.tasks, .allNotes, .daily])
    }

    func testADropTakesTheTargetsPlace() {
        var layout = SidebarLayout()
        layout.move(.chat, onto: .daily)
        XCTAssertEqual(layout.pages.prefix(4), [.chat, .daily, .allNotes, .tasks])
        layout.move(.chat, onto: .tasks)
        XCTAssertEqual(layout.pages.prefix(4), [.daily, .allNotes, .tasks, .chat])
    }

    func testAHiddenItemComesBackInItsPlace() {
        var layout = SidebarLayout()
        layout.hide(.tasks)
        XCTAssertFalse(layout.shownPages.contains(.tasks))
        XCTAssertNil(layout.show(.tasks, room: 7, available: SidebarPage.allCases))
        XCTAssertEqual(layout.shownPages.prefix(3), [.daily, .allNotes, .tasks])
        layout.hide(.folders)
        layout.show(.folders)
        XCTAssertEqual(layout.shownSections, [.pinned, .folders, .types, .tags])
    }

    func testAPageAddedToAFullRowTakesTheLastPlace() {
        var layout = SidebarLayout()
        XCTAssertEqual(layout.show(.insights, room: 7, available: SidebarPage.allCases), .memory, "it says which page made way")
        XCTAssertEqual(layout.shownPages, [.daily, .allNotes, .tasks, .chat, .graph, .canvases, .insights, .memory])
        layout.hide(.insights)
        XCTAssertEqual(layout, { var fresh = SidebarLayout(); fresh.move(.insights, onto: .memory); return fresh }())
    }

    /// Without a memory in the vault six pages show, so there is room for one more.
    func testAPageAddedToARowWithRoomPushesNothing() {
        var layout = SidebarLayout()
        XCTAssertNil(layout.show(.activity, room: 7, available: SidebarPage.allCases.filter { $0 != .memory }))
        XCTAssertEqual(layout.shownPages.last, .activity)
        XCTAssertEqual(SidebarLayout(added: layout.added.map(\.rawValue)), layout, "and it is kept")
    }
}

/// The geometry of a drag that reorders (dnd-kit's closestCenter).
final class ReorderTrackTests: XCTestCase {
    /// Three slots of 20, 100 and 20, one after the other.
    private let track = ReorderTrack(order: ["a", "b", "c"], spans: ["a": 0...20, "b": 20...120, "c": 120...140])

    func testTheTargetIsTheSlotWhoseCentreIsNearest() {
        XCTAssertEqual(track.target(of: "a", travel: 25), "a")
        XCTAssertEqual(track.target(of: "a", travel: 40), "b")
        XCTAssertEqual(track.target(of: "a", travel: 400), "c")
        XCTAssertEqual(track.target(of: "c", travel: -400), "a")
    }

    func testTheSlotsPassedMakeRoomByTheDraggedOnesLength() {
        XCTAssertEqual(track.offset(of: "a", dragging: "a", travel: 40), 40)
        XCTAssertEqual(track.offset(of: "b", dragging: "a", travel: 40), -20)
        XCTAssertEqual(track.offset(of: "c", dragging: "a", travel: 40), 0)
        XCTAssertEqual(track.offset(of: "a", dragging: "c", travel: -400), 20)
        XCTAssertEqual(track.offset(of: "b", dragging: "c", travel: -400), 20)
    }
}
