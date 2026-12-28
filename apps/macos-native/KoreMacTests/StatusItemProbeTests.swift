import AppKit
import XCTest
@testable import Kore_Native

/// PROBE, never merged: how big Kore's icon in the menu bar is drawn, so the
/// build with `MenuBarExtra` and the one with `NSStatusItem` can be compared.
@MainActor
final class StatusItemProbeTests: XCTestCase {
    func testTheIconInTheMenuBar() throws {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 2))
        let buttons = NSApp.windows.compactMap(\.contentView).flatMap(Self.buttons(in:))
        XCTAssertFalse(buttons.isEmpty, "no menu bar item found among \(NSApp.windows.map { String(describing: type(of: $0)) })")
        for button in buttons {
            print("STATUS_ITEM bounds=\(button.bounds.size) image=\(button.image?.size ?? .zero) scaling=\(button.imageScaling.rawValue) template=\(button.image?.isTemplate ?? false)")
            for name in [NSAppearance.Name.aqua, .darkAqua] {
                button.appearance = NSAppearance(named: name)
                let bitmap = try XCTUnwrap(button.bitmapImageRepForCachingDisplay(in: button.bounds))
                button.cacheDisplay(in: button.bounds, to: bitmap)
                print("STATUS_ITEM \(name.rawValue) ink=\(Self.ink(bitmap)) of \(bitmap.pixelsWide)x\(bitmap.pixelsHigh)")
                let picture = XCTAttachment(image: NSImage(cgImage: try XCTUnwrap(bitmap.cgImage), size: button.bounds.size))
                picture.name = "status-item-\(name.rawValue)"
                picture.lifetime = .keepAlways
                add(picture)
            }
        }
        let screen = XCTAttachment(string: buttons.map { "\($0.window?.frame ?? .zero)" }.joined(separator: "\n"))
        screen.lifetime = .keepAlways
        add(screen)
    }

    private static func buttons(in view: NSView) -> [NSStatusBarButton] {
        (view as? NSStatusBarButton).map { [$0] } ?? view.subviews.flatMap(buttons(in:))
    }

    /// The box around every pixel that is not clear.
    private static func ink(_ bitmap: NSBitmapImageRep) -> CGRect {
        var box = CGRect.null
        for row in 0..<bitmap.pixelsHigh {
            for column in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: column, y: row)?.alphaComponent ?? 0) > 0.1 {
                box = box.union(CGRect(x: column, y: row, width: 1, height: 1))
            }
        }
        return box
    }
}
