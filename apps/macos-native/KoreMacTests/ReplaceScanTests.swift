import XCTest
@testable import Kore_Native

/// Replace in vault, as core markdown/replace-scan.test.ts: each case is a
/// way a vault-wide replace would corrupt a note.
final class ReplaceScanTests: XCTestCase {
    private func replaceAll(_ text: String, _ needle: String, _ replacement: String, matchCase: Bool = true, wholeWord: Bool = false) -> String {
        let matches = ReplaceScan.matches(in: text, .init(needle: needle, matchCase: matchCase, wholeWord: wholeWord))
        return ReplaceScan.applying(matches, to: text, replacement: replacement)
    }

    private func live(_ text: String, _ needle: String) -> Int {
        ReplaceScan.matches(in: text, .init(needle: needle, matchCase: true, wholeWord: false)).filter { $0.skipped == nil }.count
    }

    func testFoldKeepsLength() {
        XCTAssertEqual(ReplaceScan.fold("ABC"), "abc")
        let text = "İstanbul"
        XCTAssertEqual((ReplaceScan.fold(text) as NSString).length, (text as NSString).length)
        XCTAssertTrue(ReplaceScan.fold(text).hasPrefix("İ"))
    }

    func testOffsetsAfterALengthChangingCodePoint() {
        XCTAssertEqual(replaceAll("İstanbul trip\n\nThe cat sat here.\n", "cat", "dog", matchCase: false),
                       "İstanbul trip\n\nThe dog sat here.\n")
    }

    func testEveryOccurrenceNonOverlappingLiteral() {
        XCTAssertEqual(replaceAll("cat cat cat", "cat", "dog"), "dog dog dog")
        XCTAssertEqual(replaceAll("aaaa", "aa", "b"), "bb")
        XCTAssertEqual(replaceAll("cat", "cat", #"$& $1 \n"#), #"$& $1 \n"#)
        XCTAssertTrue(ReplaceScan.matches(in: "cat", .init(needle: "")).isEmpty)
    }

    func testWholeWord() {
        XCTAssertEqual(replaceAll("category", "cat", "dog", wholeWord: true), "category")
        XCTAssertEqual(replaceAll("the cat", "cat", "dog", wholeWord: true), "the dog")
        XCTAssertEqual(replaceAll("cat_food_2026", "cat", "dog", wholeWord: true), "cat_food_2026")
        let decomposed = "cafe\u{301} open"
        XCTAssertEqual(replaceAll(decomposed, "cafe", "bar", wholeWord: true), decomposed)
        XCTAssertEqual(replaceAll("\u{1D5D6}at", "at", "og", wholeWord: true), "\u{1D5D6}at")
        XCTAssertEqual(replaceAll("at\u{1D7ED}", "at", "og", wholeWord: true), "at\u{1D7ED}")
        XCTAssertEqual(replaceAll("cat", "cat", "dog", wholeWord: true), "dog")
    }

    func testFrontmatterIsNeverRewritten() {
        XCTAssertEqual(replaceAll("---\ntitle: cat\n---\n\nThe cat sat.\n", "cat", "dog"), "---\ntitle: cat\n---\n\nThe dog sat.\n")
        XCTAssertEqual(replaceAll("\u{FEFF}---\ntitle: cat\n---\n\nThe cat sat.\n", "cat", "dog"), "\u{FEFF}---\ntitle: cat\n---\n\nThe dog sat.\n")
    }

    func testCodeIsNeverRewritten() {
        XCTAssertEqual(replaceAll("Prose cat.\n\n```\nconst cat = 1\n```\n", "cat", "dog"), "Prose dog.\n\n```\nconst cat = 1\n```\n")
        XCTAssertEqual(replaceAll("````\n```\ncat\n```\n````\n\nProse cat.\n", "cat", "dog"), "````\n```\ncat\n```\n````\n\nProse dog.\n")
        XCTAssertEqual(replaceAll("```\ncat\ncat\n", "cat", "dog"), "```\ncat\ncat\n")
        XCTAssertEqual(replaceAll("a `cat` b", "cat", "dog"), "a `cat` b")
        XCTAssertEqual(replaceAll("``a ` cat`` and cat", "cat", "dog"), "``a ` cat`` and dog")
        XCTAssertGreaterThan(live("` cat and `cat`", "cat"), 0)
    }

    func testLinkAddressesAreNeverRewritten() {
        XCTAssertEqual(replaceAll("[the cat](https://x.test/cat)\n", "cat", "dog"), "[the dog](https://x.test/cat)\n")
        XCTAssertEqual(replaceAll("[a](https://x.test/cat_(page))\n\nProse cat.\n", "cat", "dog"), "[a](https://x.test/cat_(page))\n\nProse dog.\n")
        XCTAssertEqual(replaceAll("<https://x.test/cat>", "cat", "dog"), "<https://x.test/cat>")
        XCTAssertEqual(replaceAll("see https://x.test/cat now", "cat", "dog"), "see https://x.test/cat now")
        XCTAssertEqual(replaceAll("[ref]: https://x.test/cat\n", "cat", "dog"), "[ref]: https://x.test/cat\n")
        XCTAssertEqual(replaceAll("See [[cat notes]] and cat.", "cat", "dog"), "See [[cat notes]] and dog.")
        XCTAssertEqual(replaceAll("See [[notes|my cat]].", "cat", "dog"), "See [[notes|my dog]].")
    }

    func testTheTitleIsNeverRewrittenButIsCounted() {
        let text = "# The cat note\n\nThe cat sat.\n"
        XCTAssertEqual(replaceAll(text, "cat", "dog"), "# The cat note\n\nThe dog sat.\n")
        let matches = ReplaceScan.matches(in: text, .init(needle: "cat", matchCase: true, wholeWord: false))
        XCTAssertEqual(matches.map(\.skipped), [.title, nil])
    }

    func testVaultApplyRefusesAChangedNoteAndUndoes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("replace-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "One cat.\n".write(to: root.appendingPathComponent("A.md"), atomically: true, encoding: .utf8)
        try "Two cat.\n".write(to: root.appendingPathComponent("B.md"), atomically: true, encoding: .utf8)
        let vault = Vault(root: root)
        let preview = vault.replacePreview(.init(needle: "cat", matchCase: true, wholeWord: true))
        XCTAssertEqual(preview.changeable, 2)
        try "Two cat, edited.\n".write(to: root.appendingPathComponent("B.md"), atomically: true, encoding: .utf8)
        let done = vault.applyReplace(preview, replacement: "dog")
        XCTAssertEqual(done.log.writes.count, 1)
        XCTAssertEqual(done.failures.count, 1)
        XCTAssertEqual(try vault.read("A.md"), "One dog.\n")
        XCTAssertEqual(try vault.read("B.md"), "Two cat, edited.\n")
        XCTAssertEqual(vault.undoReplace(done.log).restored, 1)
        XCTAssertEqual(try vault.read("A.md"), "One cat.\n")
    }
}
