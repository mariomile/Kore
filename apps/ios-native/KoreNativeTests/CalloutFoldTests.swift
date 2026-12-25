import XCTest
@testable import Kore_Native

/// Which callouts fold, and which start folded (`FoldSection`, iPhone and Mac).
final class CalloutFoldTests: XCTestCase {
    private func folds(_ note: String) -> [FoldSection] {
        let text = note as NSString
        var lines: [NSRange] = [], at = 0
        while at < text.length {
            let line = text.lineRange(for: NSRange(location: at, length: 0))
            lines.append(line)
            at = NSMaxRange(line)
        }
        return FoldSection.callouts(in: text, heads: lines)
    }

    func testTheSignSaysHowACalloutStarts() {
        let note = "> [!note]- Shut\n> One.\n> Two.\n\n> [!tip]+ Open\n> Three.\n\n> [!note] No sign\n> Four.\n"
        let found = folds(note)
        XCTAssertEqual(found.map(\.startsFolded), [true, false])
        XCTAssertEqual(found.map { (note as NSString).substring(with: $0.body) }, ["> One.\n> Two.\n", "> Three.\n"])
        XCTAssertEqual(found.map { $0.isFolded([]) }, [true, false])
        XCTAssertEqual(found.map { $0.isFolded(Set(found.map(\.key))) }, [false, true], "a press turns each")
    }

    /// The keys the iPhone already remembers: they must not change.
    func testKeysCountEqualCallouts() {
        XCTAssertEqual(folds("> [!Note]- Plan \n> a\n\n> [!note]+ Plan\n> b\n").map(\.key), ["callout:note:Plan:0", "callout:note:Plan:1"])
    }

    func testAHeadInsideACalloutIsItsText() {
        XCTAssertEqual(folds("> [!note]- Out\n> [!tip]- In\n> a\n").map(\.key), ["callout:note:Out:0"])
    }

    func testTheCaretAfterTheNotesLastWordIsInTheBody() {
        let text = "> [!note]- T\n> Last" as NSString
        let body = folds(text as String)[0].body
        XCTAssertTrue(body.holds(caret: text.length, in: text))
        XCTAssertFalse(body.holds(caret: body.location - 1, in: text), "the title's end")
        let closed = "> [!note]- T\n> Last\n" as NSString
        XCTAssertFalse(folds(closed as String)[0].body.holds(caret: closed.length, in: closed), "the empty line under it")
    }
}
