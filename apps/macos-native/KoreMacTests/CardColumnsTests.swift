import SwiftUI
import XCTest
@testable import Kore_Native

/// Cards wrap their words for every width they are asked at: a grid asks each
/// card on screen at its column's width and no other.
@MainActor final class CardColumnsTests: XCTestCase {
    private struct Row: Identifiable { let id: Int }

    private final class Asked { var widths: [CGFloat?] = [], built: Set<Int> = [] }

    private struct Spy: Layout {
        let asked: Asked
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            asked.widths.append(proposal.width)
            return CGSize(width: proposal.width ?? 100, height: 120)
        }
        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {}
    }

    /// 300 cards in three columns on a page of 832 by 600.
    private func lay(even: Bool) -> Asked {
        let asked = Asked()
        let page = ScrollView {
            DealtColumns(items: (0..<300).map(Row.init), count: 3, even: even) { row in
                Spy(asked: asked) { Color.clear.onAppear { asked.built.insert(row.id) } }
            }
        }
        .scrollIndicators(.never)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 832, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: page)
        window.orderFront(nil)
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let widths = Set(asked.widths.map { $0.map { "\(($0 * 10).rounded() / 10)" } ?? "nil" })
        print("card_widths even=\(even) asked=\(asked.widths.count) built=\(asked.built.count) widths=\(widths.sorted())")
        return asked
    }

    func testACardIsAskedOnlyAtItsColumnsWidth() {
        _ = lay(even: false)
        let asked = lay(even: true)
        let column = (832 - 2 * CardStyle.columnGap) / 3
        XCTAssertFalse(asked.widths.isEmpty)
        for width in asked.widths { XCTAssertEqual(width ?? -1, column, accuracy: 0.5) }
        XCTAssertGreaterThan(asked.built.count, 8, "the cards in sight are there")
        XCTAssertLessThan(asked.built.count, 100, "and only those near it: the columns stay lazy")
    }
}
