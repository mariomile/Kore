import XCTest

/// An X post the share sheet saved (byline + quote, Mario 2026-12-19: "i
/// post x come markdown ancora non vanno, al contrario di tauri") reads as
/// Tauri's card on the real app: its byline drawn, not its Markdown.
final class XPostFlowUITests: KoreFlowTestCase {
    func testASavedXPostReadsAsItsCard() {
        // CI writes the post and its author's face onto today's daily
        // (macos-native-proto.yml): the runner may read the vault, not write it.
        let app = launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 30), "today's daily has its editor")
        let byline = app.descendants(matching: .any).matching(identifier: "editor.xpost").firstMatch
        let drawn = byline.waitForExistence(timeout: 10)
        shot(app, "x-post")
        if !drawn {
            let tree = editor.debugDescription.split(separator: "\n").prefix(40).joined(separator: " | ")
            print("[e2e] x post editor tree: \(tree)")
        }
        XCTAssertTrue(drawn, "the post's byline is drawn as X's, not its Markdown")
        XCTAssertTrue(byline.label.contains("Flow Author"), "the byline names the author: \(byline.label)")
        print("[e2e] x post byline \(byline.frame)")
        XCTAssertGreaterThanOrEqual(byline.frame.height, 48, "the byline takes the face's height")
    }
}
