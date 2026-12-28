import SwiftUI
import XCTest
@testable import Kore_Native

@MainActor final class FootSectionTests: XCTestCase {
    func testFoldedSectionDoesNotPrepareTheRowsUntilOpened() {
        var preparations = 0
        func section(open: Bool) -> some View {
            FootSection(title: "Incoming backlinks", count: 150, isOpen: open) {} rows: {
                let _ = preparations += 1
                Color.clear.frame(height: 60)
            }
        }

        let host = NSHostingView(rootView: section(open: false))
        let folded = host.fittingSize.height
        XCTAssertGreaterThan(folded, 0)
        XCTAssertEqual(preparations, 0)
        host.rootView = section(open: true)
        XCTAssertGreaterThan(host.fittingSize.height, folded)
        XCTAssertGreaterThan(preparations, 0)
    }
}
