import XCTest

/// A type table with 600 notes, held to a 120 Hz frame (MotionCheck) while it
/// scrolls up and down and sideways. A Release build only, like
/// AnimationTests.
final class TypeTableSpeedTests: XCTestCase {
    private let app = XCUIApplication()
    private var vault: String { ProcessInfo.processInfo.environment["KORE_VAULT"] ?? "/nonexistent" }

    override func setUpWithError() throws {
        continueAfterFailure = true
        try Episodes.write(600, to: vault)
        _ = MotionCheck.launch(app, extra: Episodes.arguments)
        app.buttons["Notes"].firstMatch.tap()
        rest(1.5)
        named("All notes").tap()
        rest(1)
        named("Types").tap()
        rest(1)
    }

    override func tearDownWithError() throws {
        app.terminate()
        Episodes.remove(from: vault)
    }

    private func rest(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func named(_ label: String) -> XCUIElement {
        let found = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, "\(label), ")).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 8), "no \(label)")
        return found
    }

    private func point(_ across: CGFloat, _ down: CGFloat) -> XCUICoordinate {
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: across, dy: down))
    }

    func testSixHundredNotesScroll() {
        let type = named("Episode"), title = app.buttons["column-title"].firstMatch
        type.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the table shows")
        rest(2)
        let low = point(0.6, 0.8), high = point(0.6, 0.3), left = point(0.2, 0.6), right = point(0.9, 0.6)
        assertSmooth("600 rows, slow drag up", back: { high.press(forDuration: 0.02, thenDragTo: low, withVelocity: .fast, thenHoldForDuration: 0) }) {
            low.press(forDuration: 0.02, thenDragTo: high, withVelocity: .slow, thenHoldForDuration: 0)
        }
        assertSmooth("600 rows, flicks up", back: { for _ in 0..<4 { high.press(forDuration: 0.02, thenDragTo: low, withVelocity: .fast, thenHoldForDuration: 0) } }) {
            for _ in 0..<4 { low.press(forDuration: 0.02, thenDragTo: high, withVelocity: .fast, thenHoldForDuration: 0) }
        }
        assertSmooth("600 rows, sideways", back: { left.press(forDuration: 0.02, thenDragTo: right, withVelocity: .fast, thenHoldForDuration: 0) }) {
            right.press(forDuration: 0.02, thenDragTo: left, withVelocity: .fast, thenHoldForDuration: 0)
        }
        XCTAssertTrue(title.isHittable, "the header is still there")
    }

    /// Opening builds the page and reads 600 notes' fields: no turn of the
    /// main thread may pass 50 ms. The tap's own answer is told, not judged.
    func testSixHundredNotesOpen() {
        let type = named("Episode")
        assertSmooth("600 rows, the table opens", limit: 50) { type.tap() }
        XCTAssertTrue(app.buttons["column-title"].firstMatch.waitForExistence(timeout: 5), "the table shows")
    }
}
