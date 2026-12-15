import XCTest
@testable import Kore_Native

@MainActor
final class OnceTests: XCTestCase {
    func testWorksOnlyWhenTheKeyChanges() {
        let once = Once<[Int], Int>()
        var runs = 0
        func ask(_ key: [Int]) -> Int { once(key) { runs += 1; return key.count } }
        XCTAssertEqual([ask([1]), ask([1]), ask([1, 2]), ask([1])], [1, 1, 2, 1])
        XCTAssertEqual(runs, 3)
    }
}
