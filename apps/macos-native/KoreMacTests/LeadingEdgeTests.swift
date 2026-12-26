import SwiftUI
import XCTest
@testable import Kore_Native

/// Content wider than its panel or page keeps its start (Design/LeadingEdge.swift).
@MainActor
final class LeadingEdgeTests: XCTestCase {
    func testContentTooWideStartsAtTheLeadingEdge() {
        XCTAssertEqual(start(of: row(300).panelWidth(200)), 0, accuracy: 0.5)
        XCTAssertEqual(start(of: row(300).panelWidth(upTo: 200)), 0, accuracy: 0.5)
        XCTAssertEqual(start(of: PageScroll { VStack { self.row(300) } }), 0, accuracy: 0.5)
    }

    func testContentThatFitsStaysCentred() {
        XCTAssertEqual(start(of: row(100).panelWidth(200)), 50, accuracy: 0.5)
        XCTAssertEqual(start(of: PageScroll { VStack { self.row(100) } }), 50, accuracy: 0.5)
    }

    private func row(_ width: CGFloat) -> some View {
        Marker().frame(width: width, height: 20)
    }

    /// Where the row begins, from the left of a 200 pt wide container.
    private func start(of content: some View) -> CGFloat {
        let host = NSHostingView(rootView: content)
        host.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        host.layoutSubtreeIfNeeded()
        guard let mark = marker(in: host) else { XCTFail("the row is on screen"); return .nan }
        return mark.convert(mark.bounds, to: host).minX
    }

    private func marker(in view: NSView) -> NSView? {
        if view is MarkerView { return view }
        return view.subviews.lazy.compactMap { self.marker(in: $0) }.first
    }
}

private final class MarkerView: NSView {}

private struct Marker: NSViewRepresentable {
    func makeNSView(context: Context) -> MarkerView { MarkerView() }
    func updateNSView(_ view: MarkerView, context: Context) {}
}
