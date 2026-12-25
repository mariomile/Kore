import SwiftUI
import XCTest
@testable import Kore_Native

/// The names and order of the menus' actions: one name for one action, the
/// same in every menu that has it.
@MainActor
final class MenuActionsTests: XCTestCase {
    private func titles(_ items: [MenuAction]) -> [String] {
        items.map { if case .divider = $0.kind { "-" } else { $0.title } }
    }

    private func children(_ title: String, in items: [MenuAction]) -> [MenuAction] {
        for item in items where item.title == title {
            if case let .submenu(children) = item.kind { return children }
        }
        return []
    }

    private func store() async throws -> VaultStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("menus-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Projects"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try "# Offline first\n".write(to: root.appendingPathComponent("Projects/Offline first.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
        return store
    }

    func testEmptyGroupsLeaveNoLine() {
        let first = MenuAction.button("One") {}, last = MenuAction.button("Two") {}
        XCTAssertEqual(titles(MenuAction.groups([], [first], [], [last], [])), ["One", "-", "Two"])
    }

    func testANotesMenu() async throws {
        let store = try await self.store(), session = MacSession()
        let note = try XCTUnwrap(store.note(at: "Projects/Offline first.md"))
        let menu = MenuAction.note(note, store: store, session: session) { _ in }
        XCTAssertEqual(titles(menu), [
            "Open", "Open in new tab", "Open to the right", "Open in new window", "-",
            "Pin", "Rename…", "Move to", "Lock from AI", "-",
            "Copy link", "Copy as", "Attach file…", "Export as HTML…", "Show in Finder", "-",
            "Move to Trash",
        ])
        XCTAssertEqual(titles(children("Copy as", in: menu)), ["App link", "File path"])
        XCTAssertTrue(menu.allSatisfy { $0.icon != nil || $0.title.isEmpty }, "every action has its icon")
        XCTAssertEqual(menu.last?.destructive, true)
    }

    func testMoveToStopsAtTheFolderItIsIn() async throws {
        let store = try await self.store()
        guard case let .submenu(folders) = MenuAction.moveTo(current: "Projects", store: store, pick: { _ in }).kind else { return XCTFail("a submenu") }
        XCTAssertEqual(titles(folders), ["Vault", "-", "Projects"])
        XCTAssertEqual(folders.filter(\.enabled).map(\.title).filter { !$0.isEmpty }, ["Vault"])
    }

    /// macOS 27 hides an item's icon unless the item asks to keep it.
    func testIconsStayInSightInBothKindsOfMenu() throws {
        let items = MenuAction.groups(
            [.button("Rename…", icon: "Pencil") {}, .submenu("Move to", icon: "FolderMove", [.button("Vault", icon: "Home") {}])],
            [.button("Move to Trash", icon: "Trash", destructive: true) {}])
        let menus: [(String, NSMenu)] = [("AppKit", NSMenu(items)), ("SwiftUI", NSHostingMenu(rootView: MenuItems(items: items)))]
        for (kind, menu) in menus {
            let shown = drawn(menu)
            XCTAssertEqual(shown.map(\.title), ["Rename…", "Move to", "Vault", "Move to Trash"], kind)
            for item in shown {
                XCTAssertNotNil(item.image, "\(kind): \(item.title) has an icon")
                #if compiler(>=6.4)
                XCTAssertEqual(item.preferredImageVisibility, .visible, "\(kind): \(item.title) keeps its icon in sight")
                #endif
            }
        }
    }

    /// Every item of a menu and of the menus in it, filled as when it opens.
    private func drawn(_ menu: NSMenu) -> [NSMenuItem] {
        menu.update()
        return menu.items.filter { !$0.isSeparatorItem }.flatMap { [$0] + ($0.submenu.map(drawn) ?? []) }
    }

    /// A folder's menu reads the whole vault: built with its row, it cost
    /// every page change a fresh read for each folder in the sidebar.
    func testAMenuIsNotBuiltWithItsRow() {
        var built = 0
        func items() -> [MenuAction] { built += 1; return [.button("Open") {}] }
        let host = NSHostingView(rootView: Text("Row").contextMenu { MenuItems(items: items()) })
        host.frame = NSRect(x: 0, y: 0, width: 200, height: 40)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        XCTAssertEqual(built, 0, "a menu nobody opened was built")
        XCTAssertEqual(drawn(NSHostingMenu(rootView: MenuItems(items: items()))).map(\.title), ["Open"])
        XCTAssertGreaterThan(built, 0)
    }

    func testShortcutsAreFoundByNameKeysAndSection() {
        let all = ShortcutsSheet.sections
        XCTAssertEqual(ShortcutsSheet.found("reopen closed", in: all).flatMap(\.rows).map(\.1), ["⇧⌘T"])
        XCTAssertEqual(ShortcutsSheet.found("split panes", in: all).map(\.title), ["Split panes"])
        XCTAssertTrue(ShortcutsSheet.found("nothing says this", in: all).isEmpty)
        let (left, right) = ShortcutsSheet.columns(all)
        XCTAssertEqual((left + right).map(\.title), all.map(\.title), "read down the left, then the right")
        XCTAssertFalse(left.isEmpty || right.isEmpty)
    }
}
