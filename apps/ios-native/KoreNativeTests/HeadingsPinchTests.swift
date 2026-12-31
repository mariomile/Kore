import XCTest
@testable import Kore_Native

/// A pinch on a note reduces it to its headings, and one of them opens it
/// there. The note is only read: its text and its folds stay.
@MainActor
final class HeadingsPinchTests: XCTestCase {
    private static func note(sections: Int, lines: Int = 12) -> String {
        "# Slow mornings\n\nA few notes.\n\n" + (1...sections).map { section in
            "## Part \(section)\n\n" + (1...lines).map { "Line \($0) of part \(section), with words enough to read.\n" }.joined(separator: "\n") + "\n"
        }.joined()
    }

    /// The note only read, as it opens: no caret, no keyboard.
    private func page(_ text: String) -> EditorHarness {
        let harness = EditorHarness(raw: text, selection: NSRange(location: 0, length: 0), page: true)
        _ = harness.view.resignFirstResponder()
        harness.coordinator.refreshOutline()
        harness.view.layoutIfNeeded()
        return harness
    }

    private func pinched(_ harness: EditorHarness) throws -> HeadingsPage {
        let pinch = try XCTUnwrap(harness.coordinator.headingsPinch)
        pinch.begin()
        return try XCTUnwrap(pinch.page)
    }

    private func buttons(_ page: HeadingsPage) -> [UIButton] {
        page.subviews.compactMap { $0 as? UIButton }.sorted { $0.frame.minY < $1.frame.minY }
    }

    private func wait(for done: () -> Bool) {
        let end = Date().addingTimeInterval(3)
        while !done(), Date() < end { EditorHarness.spin(0.02) }
    }

    /// The bar's own list of sections works over the headings too.
    func testASectionPickedInTheBarOpensTheNoteThere() throws {
        let harness = page(Self.note(sections: 6))
        defer { harness.tearDown() }
        let list = try pinched(harness)
        list.close(to: 0.4)
        list.letGo(at: 0)
        XCTAssertEqual(list.progress, 1)
        harness.view.reveal((harness.view.text as NSString).range(of: "## Part 5").location)
        wait { list.superview == nil }
        XCTAssertNil(list.superview, "the headings give way to the note")
    }

    func testFingersPastTheMiddleLeaveTheHeadingsAndAPickOpensTheNoteThere() throws {
        let harness = page(Self.note(sections: 6))
        defer { harness.tearDown() }
        let list = try pinched(harness)
        for scale in stride(from: 1.0, through: 0.6, by: -0.05) { list.close(to: scale) }
        list.letGo(at: 0)
        XCTAssertEqual(list.progress, 1)
        XCTAssertEqual(buttons(list).map(\.accessibilityLabel), ["Slow mornings"] + (1...6).map { "Part \($0)" })
        XCTAssertEqual(buttons(list)[1].accessibilityValue, "120 words")
        XCTAssertTrue(buttons(list).allSatisfy { $0.frame.height >= 44 }, "each is a finger high")

        buttons(list)[4].sendActions(for: .primaryActionTriggered)
        let shown = try XCTUnwrap(harness.view.headingFrames([(harness.text as NSString).range(of: "## Part 4").location])[0])
        XCTAssertEqual(shown.minY, harness.view.adjustedContentInset.top, accuracy: 40, "at the top of the page")
        wait { list.superview == nil }
        XCTAssertNil(list.superview, "the note is there to read")
        XCTAssertEqual(harness.view.currentSection(), 3)
        XCTAssertEqual(harness.text, Self.note(sections: 6))
    }

    func testFingersLetGoBeforeTheMiddleGiveThePageBack() throws {
        let harness = page(Self.note(sections: 6))
        defer { harness.tearDown() }
        harness.view.setContentOffset(CGPoint(x: 0, y: 300), animated: false)
        let list = try pinched(harness)
        list.close(to: 0.85)
        list.letGo(at: 0)
        wait { list.superview == nil }
        XCTAssertNil(list.superview)
        XCTAssertEqual(harness.view.contentOffset.y, 300, accuracy: 1)
    }

    /// The keyboard leaves while the fingers close: the page gets higher.
    func testAPageThatGetsHigherKeepsItsHeadings() throws {
        let harness = page(Self.note(sections: 6))
        defer { harness.tearDown() }
        let full = harness.window.frame.height
        harness.window.frame.size.height = full - 300
        harness.window.layoutIfNeeded()
        let list = try pinched(harness)
        let low = list.frame.height
        list.close(to: 0.7)
        harness.window.frame.size.height = full
        harness.window.layoutIfNeeded()
        EditorHarness.spin(0.2)
        XCTAssertGreaterThan(harness.view.frame.height, low, "the page is higher")
        XCTAssertNotNil(list.superview, "the headings stay under the fingers")
        XCTAssertEqual(list.frame, harness.view.frame)
        list.close(to: 0.4)
        list.letGo(at: 0)
        XCTAssertEqual(list.progress, 1)
        XCTAssertEqual(buttons(list).count, 7, "each heading once")
    }

    func testAQuickPinchGoesOnByItself() throws {
        let harness = page(Self.note(sections: 3))
        defer { harness.tearDown() }
        let list = try pinched(harness)
        list.close(to: 0.85)
        list.letGo(at: -3)
        XCTAssertEqual(list.progress, 1)
    }

    /// A long note's list scrolls, and opens where the note was being read.
    func testAListLongerThanTheScreenOpensAroundTheHeadingBeingRead() throws {
        let harness = page(Self.note(sections: 60))
        defer { harness.tearDown() }
        harness.view.reveal((harness.text as NSString).range(of: "## Part 40\n").location, arriving: true)
        harness.view.layoutIfNeeded()
        let began = CACurrentMediaTime()
        let list = try pinched(harness)
        print("COST headings 61 first frame \((CACurrentMediaTime() - began) * 1000) ms")
        list.close(to: 0.4)
        list.letGo(at: 0)
        XCTAssertGreaterThan(list.contentSize.height, list.bounds.height)
        XCTAssertTrue(list.bounds.contains(buttons(list)[40].frame), "Part 40 is in sight")
    }

    func testAHeadingInAFoldOpensIt() throws {
        let harness = page("# Plan\n\n## Kept\n\nWords.\n\n### Inside\n\nMore words.\n\n## Next\n\nLast.\n")
        defer { harness.tearDown() }
        harness.coordinator.toggleFold("2:Kept:0", in: harness.view)
        XCTAssertNotNil(harness.coordinator.styler.fold(hiding: (harness.text as NSString).range(of: "### Inside").location))
        let list = try pinched(harness)
        list.close(to: 0.4)
        list.letGo(at: 0)
        buttons(list)[2].sendActions(for: .primaryActionTriggered)
        XCTAssertNil(harness.coordinator.styler.fold(hiding: (harness.text as NSString).range(of: "### Inside").location))
    }
}
