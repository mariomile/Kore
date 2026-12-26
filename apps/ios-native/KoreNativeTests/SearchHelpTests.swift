import XCTest
@testable import Kore_Native

/// The filters a search offers by name: what a button types, what is being
/// chosen, and the words a result marks.
final class SearchHelpTests: XCTestCase {
    func testAButtonTypesItsOperator() {
        XCTAssertEqual(SearchOperator.tag.typed(into: ""), "tag:")
        XCTAssertEqual(SearchOperator.folder.typed(into: "map"), "map path:")
        XCTAssertEqual(SearchOperator.phrase.typed(into: "map "), "map \"")
        XCTAssertEqual(SearchOperator.without.typed(into: "map"), "map -")
        XCTAssertEqual(SearchOperator.tag.typed(into: ">new"), "tag:", "commands have no filters")
        XCTAssertEqual(SearchOperator.folder.typed(into: "map tag:"), "map path:", "one left empty gives way")
    }

    func testAFilterBeingChosen() {
        func pending(_ query: String) -> String? {
            PendingFilter.of(query).map { "\($0.kind) '\($0.rest)' '\($0.partial)'" }
        }
        XCTAssertEqual(pending("tag:"), "tag '' ''")
        XCTAssertEqual(pending("map tag:bo"), "tag 'map' 'bo'")
        XCTAssertEqual(pending("map path:Pro"), "folder 'map' 'Pro'")
        XCTAssertEqual(pending("path:\"Trail m"), "folder '' 'Trail m'")
        XCTAssertEqual(pending("["), "type '' ''")
        XCTAssertEqual(pending("map [type:bo"), "type 'map' 'bo'")
        XCTAssertEqual(pending("[ty"), "type '' ''", "the key itself is still being typed")
        XCTAssertNil(pending("[status:do"), "another property has no list")
        XCTAssertNil(pending("tag:book "), "chosen")
        XCTAssertNil(pending("[type:book]"))
        XCTAssertNil(pending("path:\"Trail map\""))
        XCTAssertNil(pending("[[Ada"), "a link is not a filter")
        XCTAssertNil(pending("map"))
        XCTAssertNil(pending("-["), "a property can't be left out")
        XCTAssertNil(pending("http://kore.test/path:a"))
    }

    func testAChoiceCompletesTheQuery() {
        func chosen(_ query: String, _ value: String) -> String? { PendingFilter.of(query)?.choosing(value) }
        XCTAssertEqual(chosen("map tag:bo", "book"), "map tag:book ")
        XCTAssertEqual(chosen("path:", "Projects/Trail map"), "path:\"Projects/Trail map\" ")
        XCTAssertEqual(chosen("path:", "Projects"), "path:Projects ")
        XCTAssertEqual(chosen("map [", "book"), "map [type:book] ")
        XCTAssertEqual(chosen("map -tag:", "book"), "map -tag:book ")
    }

    func testAnOpenFilterIsHeldOutOfTheSearch() {
        for (query, searched) in [("map tag:bo", "map"), ("map file:", "map"), ("map -", "map"), ("map \"", "map"), ("map file:plan", "map file:plan"), ("map tag:book ", "map tag:book ")] {
            XCTAssertEqual(SearchHelp.searched(query), searched, query)
        }
    }

    func testOnlyPlainWordsCanNameANote() {
        XCTAssertTrue(SearchHelp.isPlain("Trail map"))
        for query in ["", "tag:book", "map -old", "\"trail map\"", "map tag:", "[", "> new", "\"trail", "-", "map -", "map file:"] {
            XCTAssertFalse(SearchHelp.isPlain(query), query)
        }
    }

    func testWordsAreMarkedWhereAWordStarts() {
        func marked(_ text: String, _ query: String) -> [String] {
            SearchHelp.marks(in: text, words: SearchHelp.words(query)).map { String(text[$0]) }
        }
        XCTAssertEqual(marked("Trail map launch, two maps", "map"), ["map", "map"])
        XCTAssertEqual(marked("Bitmap", "map"), [], "search finds the start of words")
        XCTAssertEqual(marked("Perché no", "perche"), ["Perché"])
        XCTAssertEqual(marked("The offline map is an offline map", "\"offline map\" tag:book"), ["offline map", "offline map"])
        XCTAssertEqual(marked("Trail map", "trail map"), ["Trail", "map"])
        XCTAssertEqual(marked("Trail map", "-map"), [])
        XCTAssertEqual(marked("東京の地図", "地図"), ["地図"])
    }

    func testALongSentenceOpensNearItsMatch() {
        XCTAssertEqual(SearchHelp.opening(of: "Three screens, one promise each. The map opens before the sign-up.", words: ["map"]),
                       "…each. The map opens before the sign-up.")
        XCTAssertEqual(SearchHelp.opening(of: "Ship the offline map to ten hikers", words: ["map"]), "Ship the offline map to ten hikers")
        XCTAssertEqual(SearchHelp.opening(of: "Nothing here says it, not even near the end", words: ["map"]), "Nothing here says it, not even near the end")
    }

    /// A type is a tag in Kore and a `type:` line in other apps.
    func testATypeIsFoundHoweverItsNotesSayIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("types-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            VaultIndex.forget(root)
            try? FileManager.default.removeItem(at: root)
        }
        for (name, text) in [
            "Dune": "---\ntags: [type/book]\n---\n# Dune\n",
            "Emma": "---\ntags: [book]\n---\n# Emma\n",
            "Ulysses": "---\ntype: Book\n---\n# Ulysses\n",
            "Ada": "---\ntags: [type/person]\n---\n# Ada\n",
            "Shelf": "# Shelf\n\nWhere a #book goes.\n",
        ] { try text.write(to: root.appendingPathComponent(name + ".md"), atomically: true, encoding: .utf8) }
        XCTAssertEqual(Vault(root: root).search("[type:book]").map(\.title).sorted(), ["Dune", "Emma", "Ulysses"])
    }
}
