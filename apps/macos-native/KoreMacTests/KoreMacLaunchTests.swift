import XCTest
@testable import Kore_Native

final class KoreMacLaunchTests: XCTestCase {
    func testScrollWorkaroundIsLimitedToMacOS27PointZero() {
        func defaults(_ major: Int, _ minor: Int, _ patch: Int = 0) -> [String: Bool] {
            KoreMacLaunch.defaults(for: .init(majorVersion: major, minorVersion: minor, patchVersion: patch))
        }
        XCTAssertEqual(defaults(27, 0, 1), ["NSApplicationUpdateCycleEnabled": false])
        XCTAssertTrue(defaults(26, 0).isEmpty)
        XCTAssertTrue(defaults(27, 1).isEmpty)
        XCTAssertTrue(defaults(28, 0).isEmpty)
    }
}
