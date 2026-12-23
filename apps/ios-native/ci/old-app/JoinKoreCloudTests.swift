import XCTest

/// Puts the old app where a real one is before its move: back in its notes,
/// joined to a Kore Cloud, with that Cloud's files on the iPhone.
@MainActor
final class JoinKoreCloudTests: XCTestCase {
    func testJoinAndSync() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        let link = try XCTUnwrap(env["KORE_PAIRING_LINK"].flatMap(URL.init(string:)))
        let arrivals = try XCTUnwrap(env["KORE_ARRIVALS"]).split(separator: ":").map(String.init)
        let app = XCUIApplication(bundleIdentifier: try XCTUnwrap(env["KORE_APP"]))
        app.launch()

        let stay = app.buttons["Stay here for now"]
        XCTAssert(stay.waitForExistence(timeout: 120), "the move screen never came")
        stay.tap()
        XCTAssert(stay.waitForNonExistence(timeout: 30), "the notes never came back")

        app.open(link)
        let connect = app.buttons["Connect"]
        XCTAssert(connect.waitForExistence(timeout: 60), app.debugDescription)
        connect.tap()

        let arrived = expectation(for: NSPredicate { _, _ in
            arrivals.allSatisfy { FileManager.default.fileExists(atPath: $0) }
        }, evaluatedWith: nil)
        wait(for: [arrived], timeout: 120)
        // One more poll, so the app also remembers what it agreed on.
        sleep(35)
    }
}
