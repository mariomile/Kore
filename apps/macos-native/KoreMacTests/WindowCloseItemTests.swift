import AppKit
import XCTest
@testable import Kore_Native

@MainActor
final class WindowCloseItemTests: XCTestCase {
    /// AppKit tells of a changed key with the menus' keys locked: one set
    /// before it returns froze the app as a menu opened.
    func testTheKeyIsPutRightOnceAppKitIsDone() throws {
        let main = try XCTUnwrap(NSApp.mainMenu)
        let holder = NSMenuItem(title: "Test", action: nil, keyEquivalent: ""), menu = NSMenu(title: "Test")
        holder.submenu = menu
        main.addItem(holder)
        defer { main.removeItem(holder) }
        let item = NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "")
        menu.addItem(item)
        XCTAssertEqual(item.title, "Close", "not while AppKit adds it")

        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(item.title, "Close Window")
        XCTAssertEqual(item.keyEquivalent, "w")
        XCTAssertEqual(item.keyEquivalentModifierMask, [.command, .shift])

        // As SwiftUI does when it writes the menus again.
        item.keyEquivalentModifierMask = [.command]
        XCTAssertEqual(item.keyEquivalentModifierMask, [.command], "not while AppKit changes it")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(item.keyEquivalentModifierMask, [.command, .shift])
    }
}
