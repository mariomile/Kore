import XCTest
@testable import Kore_Native

/// Work nobody waits for starts once the main thread is free.
@MainActor
final class MainThreadQuietTests: XCTestCase {
    func testItWaitsForTheMainThreadToRest() async {
        let watch = MainThreadWatch()
        watch.install()
        // The stretch after this wake up is the busy one.
        try? await Task.sleep(for: .milliseconds(20))
        Thread.sleep(forTimeInterval: 0.05)
        try? await Task.sleep(for: .milliseconds(1))
        let began = ContinuousClock.now
        await watch.quiet(for: .milliseconds(400), limit: .seconds(10))
        XCTAssertGreaterThan(ContinuousClock.now - began, .milliseconds(300))
    }

    func testAPageThatNeverRestsDoesNotHoldItForever() async {
        let began = ContinuousClock.now
        await MainThreadWatch().quiet(for: .seconds(100_000_000), limit: .zero)
        XCTAssertLessThan(ContinuousClock.now - began, .seconds(5))
    }
}
