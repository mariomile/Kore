import AppKit
import XCTest
@testable import Kore_Native

/// A ` ```mermaid ` fence reads as its drawing (Tauri's mermaid-diagram.tsx),
/// a ` ```math ` with a formula as KaTeX's: the fence's first line keeps the
/// card's room, the caret inside shows the code, and a measured drawing
/// grows its line in place.
@MainActor final class DiagramEmbedTests: XCTestCase {
    private let note = "# Map\n\n```mermaid\nflowchart LR\n  A --> B\n```\n\nAfter.\n\n```math\nE = mc^2\n```\n\n```math\n```\n"

    private func styled(_ text: String) -> (MacMarkdownStyler, NSTextStorage) {
        let styler = MacMarkdownStyler()
        let storage = NSTextStorage()
        storage.delegate = styler
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: text)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        return (styler, storage)
    }

    private func block(_ storage: NSTextStorage, at needle: String) -> MacEmbedBlock? {
        let at = (storage.string as NSString).range(of: needle).location
        return storage.attribute(.macEmbed, at: at, effectiveRange: nil) as? MacEmbedBlock
    }

    func testAMermaidFenceIsADiagramCardAndAFormulaAMathCard() throws {
        let (_, storage) = styled(note)
        let diagram = try XCTUnwrap(block(storage, at: "```mermaid"))
        guard case .diagram = diagram.kind else { return XCTFail("a diagram card") }
        XCTAssertEqual(diagram.body, "flowchart LR\n  A --> B")
        let formula = try XCTUnwrap(block(storage, at: "```math\nE"))
        guard case .math = formula.kind else { return XCTFail("a formula card") }
        XCTAssertEqual(formula.body, "E = mc^2")
        XCTAssertNil(block(storage, at: "```math\n```"), "an empty formula stays code, as in Tauri")
        XCTAssertNil(block(storage, at: "After."))
    }

    func testTheCaretInsideShowsTheCode() {
        let (styler, storage) = styled(note)
        let inside = (storage.string as NSString).range(of: "A --> B").location
        styler.moveCaret(to: inside, in: storage)
        XCTAssertNil(block(storage, at: "```mermaid"), "the code, to edit")
        styler.moveCaret(to: 0, in: storage)
        XCTAssertNotNil(block(storage, at: "```mermaid"), "the drawing again")
    }

    func testAMeasuredDrawingGrowsItsLineKeepingItsCard() throws {
        let (styler, storage) = styled(note)
        let card = try XCTUnwrap(block(storage, at: "```mermaid"))
        styler.embedMeasured(card.key, height: 321, in: storage)
        let after = try XCTUnwrap(block(storage, at: "```mermaid"))
        XCTAssertTrue(after === card, "the card on screen stays")
        let at = (storage.string as NSString).range(of: "```mermaid").location
        let style = try XCTUnwrap(storage.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(style.minimumLineHeight, 321)
    }

    func testAnUnclosedFenceStaysCode() {
        let (_, storage) = styled("# Open\n\n```mermaid\nflowchart LR\n  A --> B\n")
        XCTAssertNil(block(storage, at: "```mermaid"))
    }
}
