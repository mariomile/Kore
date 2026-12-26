import XCTest
@testable import Kore_Native

/// The time an answer has while the user is in another app.
final class BackgroundTimeTests: XCTestCase {
    /// iOS takes the time back from work that stops moving: half an hour of
    /// beats must each move the bar, and only the end may fill it.
    func testTheBarAlwaysMovesAndNeverFillsByItself() {
        var done: Int64 = 0
        for _ in 0..<900 {
            let next = AnswerProgress.after(done)
            XCTAssertGreaterThan(next, done)
            XCTAssertLessThan(next, AnswerProgress.total)
            done = next
        }
        XCTAssertEqual(AnswerProgress.after(AnswerProgress.total - 1), AnswerProgress.total - 1)
    }

    #if os(iOS)
    /// iOS refuses an identifier Info.plist doesn't permit, or one outside
    /// the app's own.
    @MainActor
    func testInfoPlistPermitsTheAnswersOwnTime() throws {
        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
        XCTAssertTrue(permitted?.contains(BackgroundTime.identifiers + "*") == true)
        XCTAssertTrue(BackgroundTime.identifiers.hasPrefix(try XCTUnwrap(Bundle.main.bundleIdentifier) + "."))
    }
    #endif
}
