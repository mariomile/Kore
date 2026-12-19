import AppKit
import XCTest

/// An X post the share sheet saved (byline + quote, Mario 2026-12-19: "i
/// post x come markdown ancora non vanno, al contrario di tauri") reads as
/// Tauri's card on the real app: its byline drawn, not its Markdown.
final class XPostFlowUITests: KoreFlowTestCase {
    func testASavedXPostReadsAsItsCard() throws {
        let vault = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "")
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let daily = vault.appendingPathComponent("daily/\(formatter.string(from: Date())).md")
        // The author's face, as the share sheet keeps it under assets/.
        let face = NSImage(size: NSSize(width: 80, height: 80), flipped: false) { rect in
            NSColor.systemTeal.setFill(); rect.fill(); return true
        }
        let assets = vault.appendingPathComponent("assets")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let tiff = try XCTUnwrap(face.tiffRepresentation)
        let jpeg = try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [:]))
        try jpeg.write(to: assets.appendingPathComponent("x-avatar-flow_author.jpg"))
        let post = """

        ## Links
        - ![|40](assets/x-avatar-flow_author.jpg) **Flow Author** [@flow_author](https://x.com/flow_author) [17 Dec 2026](https://x.com/flow_author/status/2001234567890123456) [[X posts]]
          > We are in the hottest B2B ad sales market I've ever seen.
          >
          > If you're a B2B creator, now is the time to get rich.

        """
        let before = (try? String(contentsOf: daily, encoding: .utf8)) ?? "# Today\n"
        try (before + post).write(to: daily, atomically: true, encoding: .utf8)

        let app = launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 30), "today's daily has its editor")
        let byline = app.descendants(matching: .any).matching(identifier: "editor.xpost").firstMatch
        let drawn = byline.waitForExistence(timeout: 10)
        shot(app, "x-post")
        XCTAssertTrue(drawn, "the post's byline is drawn as X's, not its Markdown")
        XCTAssertTrue(byline.label.contains("Flow Author"), "the byline names the author: \(byline.label)")
        print("[e2e] x post byline \(byline.frame)")
        XCTAssertGreaterThanOrEqual(byline.frame.height, 48, "the byline takes the face's height")
    }
}
