import XCTest
@testable import Kore_Native

/// The shape and the name a card gives a file before anything is drawn.
final class CardLookTests: XCTestCase {
    func testAPictureKeepsItsShapeAndASmallOneItsSize() {
        XCTAssertEqual(CardLook(pixels: CGSize(width: 800, height: 400)), .picture(ratio: 2))
        XCTAssertEqual(CardLook(pixels: CGSize(width: 120, height: 60)), .icon(CGSize(width: 60, height: 30)))
        XCTAssertEqual(CardLook(pixels: CGSize(width: 48, height: 48)), .icon(CGSize(width: 40, height: 40)), "never too small to recognise")
        XCTAssertEqual(CardLook(pixels: CGSize(width: 16, height: 16)), .icon(CGSize(width: 16, height: 16)), "nor larger than it is")
    }

    func testAnSVGTakesItsBoxElseItsSize() {
        XCTAssertEqual(CardLook.svgRatio(#"<svg width="10" viewBox="0 0 300,100">"#), 3)
        XCTAssertEqual(CardLook.svgRatio(#"<?xml version="1.0"?><svg height='50px' width='100px'/>"#), 2)
        XCTAssertNil(CardLook.svgRatio(#"<svg viewBox="0 0 0 0">"#))
        XCTAssertNil(CardLook.svgRatio("<html>"))
    }

    func testAFileIsNamedByItsKind() {
        func name(_ path: String) -> String { VaultFile(path: path, modified: .distantPast, bytes: 1).kindName }
        XCTAssertEqual(["a.pdf", "a.html", "clip.mov", "parts.zip", "LICENSE"].map(name), ["PDF", "Web page", "Video", "ZIP", "File"])
        XCTAssertEqual(CardLook(named: URL(fileURLWithPath: "/v/costs.CSV")), .table)
        XCTAssertEqual(CardLook(named: URL(fileURLWithPath: "/v/parts.zip")), .plain(.noPreview))
    }

    func testNotesAndFilesMakeOneStreamInOrder() {
        func note(_ title: String, _ time: TimeInterval) -> NoteSummary {
            NoteSummary(path: title + ".md", title: title, preview: "", modified: Date(timeIntervalSince1970: time), folder: "")
        }
        func pdf(_ title: String, _ time: TimeInterval) -> VaultFile {
            VaultFile(path: title + ".pdf", modified: Date(timeIntervalSince1970: time), bytes: 1)
        }
        XCTAssertEqual(CardItem.merged([note("c", 9), note("a", 2)], [pdf("b", 5), pdf("d", 1)], by: .newest).map(\.id), ["c.md", "b.pdf", "a.md", "d.pdf"])
        XCTAssertEqual(CardItem.merged([note("a", 2), note("c", 9)], [pdf("b", 5)], by: .title).map(\.id), ["a.md", "b.pdf", "c.md"])
    }
}
