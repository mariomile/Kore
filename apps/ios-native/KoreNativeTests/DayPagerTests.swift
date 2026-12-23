import SwiftUI
import XCTest
@testable import Kore_Native

/// Daily's pages: built ahead, let go for good, and one at a time for VoiceOver.
@MainActor
final class DayPagerTests: XCTestCase {
    /// A page that says when it is made and when its view is torn down, as
    /// the editor's is (that is where it saves what was typed).
    private struct Probe: UIViewRepresentable {
        final class Log { var made: [Date] = [], gone: [Date] = [] }
        let day: Date, log: Log
        func makeUIView(context: Context) -> UIView { log.made.append(day); return UIView() }
        func updateUIView(_ view: UIView, context: Context) {}
        func makeCoordinator() -> Probe { self }
        static func dismantleUIView(_ view: UIView, coordinator: Probe) { coordinator.log.gone.append(coordinator.day) }
    }

    private let log = Probe.Log()
    private let today = Calendar.current.startOfDay(for: .now)
    private var window: UIWindow!
    private var pager: DayPagerController!
    private var rested: [Date] = []

    private func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: today) ?? today }
    private func wait(_ seconds: Double) { RunLoop.main.run(until: .now + seconds) }
    private var shown: [CGFloat] { pager.children.filter { !$0.view.accessibilityElementsHidden }.map(\.view.frame.minX) }
    private var scroll: UIScrollView { pager.view.subviews.compactMap { $0 as? UIScrollView }[0] }

    override func setUp() async throws {
        pager = DayPagerController(day: today)
        pager.makePage = { [log] in AnyView(Probe(day: $0, log: log)) }
        pager.onRest = { [weak self] in self?.rested.append($0) }
        // The suite can start before the freshly launched host app has
        // connected its scene (the first suite after a boot): wait for it.
        let deadline = Date.now + 10
        while UIApplication.shared.connectedScenes.first == nil, Date.now < deadline { wait(0.05) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        window = UIWindow(windowScene: scene)
        window.rootViewController = pager
        window.isHidden = false
        window.layoutIfNeeded()
    }

    override func tearDown() async throws { window?.isHidden = true; window = nil; pager = nil }

    func testTwoDaysEachSideAreReady() {
        wait(1)
        XCTAssertEqual(Set(log.made), Set((-2...2).map(day)))
        XCTAssertEqual(shown, [scroll.contentOffset.x], "only the day on show is there for VoiceOver")
    }

    func testADayLeftBehindIsTornDown() {
        wait(1)
        pager.show(day(10), slides: true)
        wait(1.5)
        XCTAssertEqual(Set(log.gone), Set((-2...2).map(day)), "each page left saves and goes")
        XCTAssertEqual(Set(log.made).subtracting(log.gone), Set((8...12).map(day)))
    }

    func testAPageTurnedByVoiceOverIsTheDayOnShow() {
        wait(1)
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x + scroll.bounds.width, y: 0), animated: true)
        wait(1)
        XCTAssertEqual(rested, [day(1)])
    }

    func testAJumpYearsAwayAndBack() {
        wait(1)
        for offset in [1000, 1001, -900, 0] {
            pager.show(day(offset), slides: true)
            wait(1)
            XCTAssertTrue(log.made.contains(day(offset)))
            XCTAssertEqual(shown, [scroll.contentOffset.x], "day \(offset) is on screen")
        }
        XCTAssertEqual(rested, [], "a day picked elsewhere is not a swipe")
    }
}
