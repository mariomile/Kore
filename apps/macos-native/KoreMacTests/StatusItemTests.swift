import AppKit
import XCTest
@testable import Kore_Native

@MainActor
final class StatusItemTests: XCTestCase {
    func testMenuCommandsAndTemplateSurviveAppearanceChanges() throws {
        let item = AppDelegate.makeStatusItem()
        defer { NSStatusBar.system.removeStatusItem(item) }
        let button = try XCTUnwrap(item.button)
        let image = try XCTUnwrap(button.image)
        XCTAssertTrue(image.isTemplate)
        XCTAssertEqual(image.size, NSSize(width: 18, height: 18))
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            button.appearance = NSAppearance(named: appearance)
            button.displayIfNeeded()
            XCTAssertTrue(button.image === image)
        }
        let items = try XCTUnwrap(item.menu).items
        XCTAssertEqual(items.filter { !$0.isSeparatorItem }.map(\.title), ["Quick Entry", "New Note", "Today", "Open Kore"])
        XCTAssertTrue(items.dropFirst(3).first?.isSeparatorItem == true)
        for command in items where !command.isSeparatorItem {
            XCTAssertTrue(command.isEnabled)
            XCTAssertNotNil(command.target)
            XCTAssertNotNil(command.action)
        }
    }
}
