import SwiftUI
import XCTest
@testable import Kore_Native

/// A page of notes on screen changing layout: its titles are read where they
/// were, travel, and are the new layout's again.
@MainActor
final class ViewSwitchTests: XCTestCase {
    @Observable final class Shown { var cards = false }

    /// ⇧⌘[ and ⇧⌘] by what the key types; where a bracket takes Option, by its US place.
    func testTheViewShortcutsFollowTheCharacterOnTheKey() {
        let steps: [(String?, UInt16, Int?)] = [("}", 30, 1), ("{", 33, -1), ("}", 24, 1), ("{", 27, -1),
                                                ("*", 30, 1), ("é", 33, -1), ("+", 30, nil), ("?", 33, nil), ("a", 0, nil), (nil, 0, nil)]
        for (characters, key, step) in steps {
            XCTAssertEqual(CollectionPage.viewStep(characters, key: key), step, "\(characters ?? "nothing") on \(key)")
        }
    }

    private struct Page: View {
        let flight: TitleFlight
        let shown: Shown
        let titles = ["Atlas", "Garden", "Harbor"]

        var body: some View {
            Group {
                if shown.cards {
                    HStack { ForEach(titles, id: \.self) { title($0, .title) } }
                } else {
                    VStack(alignment: .leading) { ForEach(titles, id: \.self) { title($0, .body) } }
                }
            }
            .frame(width: 600, height: 300, alignment: .topLeading)
            .fliesTitles(flight, ink: .primary)
        }

        private func title(_ name: String, _ font: Font) -> some View {
            Text(name).font(font).flyingTitle(name, name, look: .init(font: font))
        }
    }

    override func setUp() async throws { UserDefaults.standard.set(true, forKey: "KoreFullMotion") }
    override func tearDown() async throws { UserDefaults.standard.removeObject(forKey: "KoreFullMotion") }

    private func wait(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    func testTheTitlesTravelAndLand() {
        let flight = TitleFlight(), shown = Shown()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Page(flight: flight, shown: shown))
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.orderBack(nil)
        defer { window.close() }
        wait(1) { flight.isHeld }
        XCTAssertFalse(flight.asks, "titles say where they are only during a flight")

        flight.change { shown.cards = true }
        wait(1) { shown.cards }
        XCTAssertTrue(shown.cards, "the old titles were read")
        XCTAssertEqual(flight.away, ["Atlas", "Garden", "Harbor"])
        wait(1) { flight.flyers.contains { $0.mark.look.font == .title } }
        let ends = Dictionary(uniqueKeysWithValues: flight.flyers.map { ($0.id, $0.mark.frame) })
        XCTAssertEqual(ends["Atlas"]?.minY ?? -1, ends["Harbor"]?.minY ?? -2, accuracy: 1, "side by side now")
        XCTAssertLessThan(ends["Atlas"]?.maxX ?? .infinity, ends["Garden"]?.minX ?? 0)

        wait(3) { !flight.asks }
        XCTAssertFalse(flight.asks)
        XCTAssertTrue(flight.away.isEmpty, "the layout draws its titles again")
    }

    func testACardKnowsWhereItsTitleIs() {
        let card = { (pinned: Bool) in CardContent(title: "A long title that takes more than one line on a narrow card", isPinned: pinned, chips: [], look: nil, tags: [], day: "Today", inks: 0) }
        let plain = CardFaceView.titleBox(card(false), width: 200), pinned = CardFaceView.titleBox(card(true), width: 200)
        XCTAssertEqual(plain.origin, CGPoint(x: MacTokens.space4, y: MacTokens.space4))
        XCTAssertEqual(plain.width, 200 - 2 * MacTokens.space4)
        XCTAssertGreaterThan(plain.height, 30, "every line of it")
        XCTAssertLessThan(pinned.width, plain.width, "beside the pin")
    }
}
