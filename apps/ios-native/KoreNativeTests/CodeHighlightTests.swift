import XCTest
@testable import Kore_Native

final class CodeHighlightTests: XCTestCase {
    private func kinds(_ line: String, _ language: String) -> [String] {
        CodeHighlight.spans(line, language: language).map { "\((line as NSString).substring(with: $0.range)):\($0.kind)" }
    }

    func testLanguageFromOpener() {
        XCTAssertEqual(CodeHighlight.language(ofOpener: "```Swift"), "swift")
        XCTAssertEqual(CodeHighlight.language(ofOpener: "```ts {1,3}"), "ts")
        XCTAssertEqual(CodeHighlight.language(ofOpener: "```"), "")
        XCTAssertEqual(CodeHighlight.language(ofOpener: "```swift\n"), "swift")
    }

    func testSwiftLine() {
        XCTAssertEqual(kinds("let x = \"if\" // return 2", "swift"), ["let:keyword", "\"if\":string", "// return 2:comment"])
    }

    func testPythonNumbersAndComments() {
        XCTAssertEqual(kinds("def f(): return 42 # done", "python"), ["def:keyword", "return:keyword", "42:number", " # done:comment"])
    }

    func testUnknownLanguageStaysPlain() {
        XCTAssertTrue(CodeHighlight.spans("let x = 1", language: "").isEmpty)
        XCTAssertTrue(CodeHighlight.spans("let x = 1", language: "mermaid").isEmpty)
    }

    func testJSONKeysAreStrings() {
        XCTAssertEqual(kinds("{\"a\": true, \"b\": 1}", "json"), ["\"a\":string", "true:keyword", "\"b\":string", "1:number"])
    }
}

@MainActor
final class CodeHighlightStylerTests: XCTestCase {
    func testFenceLineIsColoured() {
        let text = "# T\n\n```swift\nlet x = 1\n```\n"
        let storage = NSTextStorage(string: text)
        let styler = MarkdownStyler()
        styler.restyleAll(storage)
        let at = (text as NSString).range(of: "let").location
        let colour = storage.attribute(.foregroundColor, at: at, effectiveRange: nil) as? UIColor
        let t = UITraitCollection(userInterfaceStyle: .dark)
        XCTAssertEqual(colour?.resolvedColor(with: t), Tokens.accent.resolvedColor(with: t))
    }
}
