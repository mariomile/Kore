import SwiftUI
import XCTest
@testable import Kore_Native

/// The rows of a long list stand where a `VStack` would put them, and are
/// measured once each: not again at their least and their greatest height.
@MainActor final class BatchedRowsTests: XCTestCase {
    private struct Line: Identifiable {
        let id: Int
        var words: String { "Line \(id) of the harbour log" + String(repeating: ", tide after tide", count: id % 9) + "." }
    }

    private final class Asked { var heights: [CGFloat?] = [] }

    /// Notes each height its row is asked to take.
    private struct Listening: Layout {
        let asked: Asked

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            asked.heights.append(proposal.height)
            return subviews.first?.sizeThatFits(proposal) ?? .zero
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: proposal)
        }
    }

    private let lines = (1...12).map(Line.init)

    /// Three lines at most, as a backlink's words.
    private func row(_ line: Line) -> some View {
        Text(line.words).lineLimit(3).padding(.bottom, 7).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func height(of list: some View, width: CGFloat) -> CGFloat {
        NSHostingView(rootView: list.frame(width: width)).fittingSize.height
    }

    func testTheRowsAreAsTallAsInAStack() {
        for width: CGFloat in [180, 420, 900] {
            let stack = height(of: VStack(alignment: .leading, spacing: 0) { ForEach(lines, content: row) }, width: width)
            XCTAssertGreaterThan(stack, 200)
            XCTAssertEqual(height(of: BatchedRows(items: lines, row: row), width: width), stack, accuracy: 0.5, "\(width) wide")
        }
    }

    func testARowIsAskedOnlyForTheHeightItWants() async throws {
        let asked = Asked()
        let list = BatchedRows(items: lines) { line in Listening(asked: asked) { self.row(line) } }
        _ = LiveWindow.make(VStack(spacing: 0) { list; Spacer(minLength: 0) }, size: NSSize(width: 420, height: 700), in: self)
        try await LiveWindow.live(0.3)
        XCTAssertGreaterThanOrEqual(asked.heights.count, lines.count)
        XCTAssertEqual(asked.heights.compactMap(\.self), [])
    }

    func testEveryBatchComesIn() async throws {
        final class Seen { var height: CGFloat = 0 }
        let many = (1...40).map(Line.init), seen = Seen()
        let list = BatchedRows(items: many) { _ in Color.clear.frame(height: 30) }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { seen.height = $0 }
        _ = LiveWindow.make(ScrollView { list }, size: NSSize(width: 420, height: 400), in: self)
        try await LiveWindow.live(1)
        XCTAssertEqual(seen.height, 1200, accuracy: 0.5)
    }
}
