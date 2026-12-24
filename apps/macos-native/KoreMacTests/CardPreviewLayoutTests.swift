import SwiftUI
import XCTest
@testable import Kore_Native

@MainActor final class CardPreviewLayoutTests: XCTestCase {
    func testPlacementReusesUnclippedHeightUntilTheColumnChangesWidth() {
        var cache = CardPreviewLayout.Cache()
        var calls = 0
        func measure(_ width: CGFloat?) -> CGSize {
            cache.naturalSize(at: width) {
                calls += 1
                return CGSize(width: width ?? 420, height: width == 240 ? 216 : 108)
            }
        }

        XCTAssertEqual(measure(nil).width, 420)
        XCTAssertEqual(measure(240).height, 216)
        XCTAssertEqual(measure(240).height, 216, "Placement needs the height before clipping to decide whether to fade.")
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(measure(320).height, 108)
        XCTAssertEqual(calls, 3)
    }

    func testReplacingThePreviewAtTheSameWidthUpdatesTheCardHeight() {
        func preview(_ height: CGFloat) -> some View {
            CardPreviewLayout(limit: 180) {
                Color.clear.frame(height: height)
                Color.clear
            }
            .frame(width: 240)
        }
        let host = NSHostingView(rootView: preview(72))
        XCTAssertEqual(host.fittingSize.height, 72, accuracy: 0.5)
        host.rootView = preview(300)
        XCTAssertEqual(host.fittingSize.height, 180, accuracy: 0.5)
        host.rootView = preview(48)
        XCTAssertEqual(host.fittingSize.height, 48, accuracy: 0.5)
    }
}
