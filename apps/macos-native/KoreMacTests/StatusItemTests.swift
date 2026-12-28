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
        XCTAssertEqual(image.size, NSSize(width: 24, height: 24))
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            button.appearance = NSAppearance(named: appearance)
            button.displayIfNeeded()
            XCTAssertTrue(button.image === image)
            XCTAssertEqual(try drawnHeight(of: button), 22, accuracy: 1, "the icon is cut or shrunk")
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

    /// How many points tall the icon is as drawn, clear edges left out.
    private func drawnHeight(of button: NSStatusBarButton) throws -> CGFloat {
        let bitmap = try XCTUnwrap(button.bitmapImageRepForCachingDisplay(in: button.bounds))
        button.cacheDisplay(in: button.bounds, to: bitmap)
        let rows = (0..<bitmap.pixelsHigh).filter { row in
            (0..<bitmap.pixelsWide).contains { (bitmap.colorAt(x: $0, y: row)?.alphaComponent ?? 0) > 0.1 }
        }
        let height = CGFloat(try XCTUnwrap(rows.last) - (try XCTUnwrap(rows.first)) + 1)
        return height * button.bounds.height / CGFloat(bitmap.pixelsHigh)
    }
}
