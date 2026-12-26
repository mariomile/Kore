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
        let byline = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'editor.xpost' OR label BEGINSWITH 'X post by'")).firstMatch
        let drawn = byline.waitForExistence(timeout: 10)
        shot(app, "x-post")
        if !drawn {
            let tree = editor.debugDescription.split(separator: "\n").filter { $0.contains("X post") || $0.contains("StaticText") }.prefix(30).joined(separator: " | ")
            print("[e2e] x post editor tree: \(tree)")
        }
        XCTAssertTrue(drawn, "the post's byline is drawn as X's, not its Markdown")
        XCTAssertTrue(byline.label.contains("Flow Author"), "the byline names the author: \(byline.label)")
        print("[e2e] x post byline \(byline.frame)")
        XCTAssertGreaterThanOrEqual(byline.frame.height, 48, "the byline takes the face's height")

        // A click on the byline opens the post on X (Mario 2026-12-19: "ci
        // deve essere anche il link cliccabile"), in Kore's browser.
        byline.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0)).withOffset(CGVector(dx: 0, dy: 24)).click()
        let address = app.textFields["Search or enter address"].firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 10), "the post opens in the browser")
        let opened = NSPredicate(format: "value CONTAINS 'flow_author/status/2001234567890123456'")
        let shown = expectation(for: opened, evaluatedWith: address)
        wait(for: [shown], timeout: 10)
        shot(app, "x-post-opened")
    }
}
