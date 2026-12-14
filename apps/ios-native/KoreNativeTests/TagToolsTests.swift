import XCTest
@testable import Kore_Native

// The chat's tag tools on a temp vault: icon resolve, set_tag_icon, set_tag_schema.

final class TagToolsTests: XCTestCase {
    private var root: URL!
    private var tools: VaultTools!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("tagtools-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        tools = VaultTools(vault: Vault(root: root), allowPrivate: false)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func put(_ path: String, _ body: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try body.write(to: url, atomically: true, encoding: .utf8)
    }

    private func text(_ path: String) -> String { (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? "" }

    private func refused(_ expected: String, line: UInt = #line, _ body: () throws -> VaultTools.Output) {
        XCTAssertThrowsError(try body(), line: line) { XCTAssertEqual($0.localizedDescription, expected, line: line) }
    }

    private func prop(_ name: String, _ type: String, key: String? = nil, options: [String]? = nil, replaces: String? = nil) -> [String: Any] {
        var map: [String: Any] = ["name": name, "type": type]
        if let key { map["key"] = key }
        if let options { map["options"] = options }
        if let replaces { map["replaces"] = replaces }
        return map
    }

    private let book = "---\nkore: tag\nicon: icon:book\nproperties:\n  - name: Author\n    key: author\n    type: text\n  - name: Rating\n    key: rating\n    type: rating\n---\nBody stays.\n"

    // MARK: Icons

    func testResolveIcon() {
        XCTAssertEqual(TagToolRules.resolveIcon("hash"), "icon:hash")
        XCTAssertEqual(TagToolRules.resolveIcon(" icon:folder "), "icon:folder")
        XCTAssertEqual(TagToolRules.resolveIcon("\u{1F3E2}"), "\u{1F3E2}")
        for unknown in ["building-2", "icon:gavel", "hello", "\u{1F3E2}\u{1F3E2}", "assets/a.png", "7", ""] {
            XCTAssertNil(TagToolRules.resolveIcon(unknown), unknown)
        }
        XCTAssertTrue(TagSymbols.all.count > 200)
        XCTAssertEqual(TagSymbols.names.count, TagSymbols.all.count)
    }

    func testListTagIconsAndListingShowIconAndPropertyCount() throws {
        XCTAssertTrue(try tools.run("list_tag_icons", input: [:]).text.contains("- hash: "))
        try put("tags/book.md", book)
        try put("tags/idea.md", "---\nkore: tag\n---\n")
        try put("tags/secret.md", "---\nkore: tag\nprivate: true\nicon: \u{1F512}\n---\n")
        let listing = tools.tagListing([TagCount(tag: "Book", count: 3), TagCount(tag: "misc", count: 1)])
        XCTAssertTrue(listing.contains("#Book (3 notes, icon: icon:book, 2 properties)"), listing)
        XCTAssertTrue(listing.contains("#misc (1 note)"), listing)
        XCTAssertTrue(listing.contains("#idea (0 notes, icon: none, 0 properties)"), listing)
        XCTAssertFalse(listing.contains("secret"), listing)
    }

    func testSetTagIconWritesAndKeepsEveryOtherLine() throws {
        try put("tags/book.md", book)
        let out = try tools.run("set_tag_icon", input: ["tag": "#Book", "icon": "hash"])
        XCTAssertEqual(out.wrote, ["tags/book.md"])
        XCTAssertEqual(text("tags/book.md"), book.replacingOccurrences(of: "icon: icon:book", with: "icon: icon:hash"))
        let change = try XCTUnwrap(out.activity.changes?.first)
        XCTAssertEqual(change.before, book)
        XCTAssertEqual(change.after, text("tags/book.md"))
        try ChatUndo.revert(try XCTUnwrap(out.activity.changes), in: tools.vault)
        XCTAssertEqual(text("tags/book.md"), book)
        XCTAssertEqual(tools.vault.noteTypes().first?.icon, "icon:book")
    }

    func testSetTagIconRefusesUnchangedUnknownAndRemovesWithNull() throws {
        try put("tags/book.md", book)
        refused(TagToolText.iconUnchanged) { try tools.run("set_tag_icon", input: ["tag": "book", "icon": "book"]) }
        refused(TagToolText.unknownIcon) { try tools.run("set_tag_icon", input: ["tag": "book", "icon": "gavel"]) }
        refused(TagToolText.invalidTag) { try tools.run("set_tag_icon", input: ["tag": "two words", "icon": "hash"]) }
        _ = try tools.run("set_tag_icon", input: ["tag": "book", "icon": NSNull()])
        XCTAssertFalse(text("tags/book.md").contains("icon:"))
        XCTAssertNil(tools.vault.noteTypes().first?.icon)
        refused(TagToolText.iconUnchanged) { try tools.run("set_tag_icon", input: ["tag": "book", "icon": NSNull()]) }
    }

    func testSetTagIconCreatesAMissingDefinitionAndRefusesPrivateAndPlainNotes() throws {
        let out = try tools.run("set_tag_icon", input: ["tag": "recipe", "icon": "\u{1F370}"])
        XCTAssertNil(out.activity.changes?.first?.before)
        XCTAssertEqual(tools.vault.noteTypes().map(\.key), ["recipe"])
        XCTAssertEqual(tools.vault.noteTypes().first?.icon, "\u{1F370}")
        try put("tags/secret.md", "---\nkore: tag\nprivate: true\n---\n")
        refused(TagToolText.privateDefinition) { try tools.run("set_tag_icon", input: ["tag": "secret", "icon": "hash"]) }
        try put("tags/plain.md", "Just a note.\n")
        refused(TagToolText.unmarkedDefinition) { try tools.run("set_tag_icon", input: ["tag": "plain", "icon": "hash"]) }
        XCTAssertEqual(text("tags/plain.md"), "Just a note.\n")
    }

    // MARK: Schema

    func testSetTagSchemaAddsAndKeepsAndKeepsTheRestOfTheNote() throws {
        try put("tags/book.md", book)
        let out = try tools.run("set_tag_schema", input: ["tag": "book", "properties": [
            prop("Author", "text", key: "author"), prop("Rating", "rating"), prop("Read on", "date"), prop("Status", "status", options: [" To read ", "Done", ""]),
        ]])
        let type = try XCTUnwrap(tools.vault.noteTypes().first)
        XCTAssertEqual(type.properties.map(\.key), ["author", "rating", "read-on", "status"])
        XCTAssertEqual(type.properties.last?.options, ["To read", "Done"])
        XCTAssertEqual(type.icon, "icon:book")
        XCTAssertTrue(text("tags/book.md").hasSuffix("---\nBody stays.\n"))
        XCTAssertEqual(out.wrote, ["tags/book.md"])
        try ChatUndo.revert(try XCTUnwrap(out.activity.changes), in: tools.vault)
        XCTAssertEqual(text("tags/book.md"), book)
    }

    func testSetTagSchemaRefusesUnchangedAndRemovesWhatIsLeftOut() throws {
        try put("tags/book.md", book)
        let same = [prop("Author", "text"), prop("Rating", "rating")]
        refused(TagToolText.schemaUnchanged) { try tools.run("set_tag_schema", input: ["tag": "book", "properties": same]) }
        refused(TagToolText.schemaUnchanged) { try tools.run("set_tag_schema", input: ["tag": "BOOK", "properties": same]) }
        _ = try tools.run("set_tag_schema", input: ["tag": "book", "properties": [prop("Rating", "rating")]])
        XCTAssertEqual(tools.vault.noteTypes().first?.properties.map(\.key), ["rating"])
        _ = try tools.run("set_tag_schema", input: ["tag": "book", "properties": [] as [Any]])
        XCTAssertEqual(tools.vault.noteTypes().first?.properties.count, 0)
    }

    func testRenameMovesEachNotesValueAndEveryNoteIsUndoable() throws {
        try put("tags/book.md", book)
        let dune = "---\ntags:\n  - book\nauthor: Frank Herbert\nmood: good\n---\nDune.\n"
        let emma = "---\nauthor: Jane Austen\n---\nEmma.\n"
        let plain = "No frontmatter.\n"
        try put("Dune.md", dune); try put("Emma.md", emma); try put("Plain.md", plain)
        let out = try tools.run("set_tag_schema", input: ["tag": "book", "properties": [prop("Writer", "text", key: "writer", replaces: "author"), prop("Rating", "rating")]])
        XCTAssertEqual(tools.vault.noteTypes().first?.properties.map(\.key), ["writer", "rating"])
        XCTAssertEqual(text("Dune.md"), dune.replacingOccurrences(of: "author:", with: "writer:"))
        XCTAssertEqual(text("Emma.md"), "---\nwriter: Jane Austen\n---\nEmma.\n")
        XCTAssertEqual(text("Plain.md"), plain)
        XCTAssertEqual(Set(out.wrote), ["tags/book.md", "Dune.md", "Emma.md"])
        XCTAssertEqual(out.activity.changes?.count, 3)
        try ChatUndo.revert(try XCTUnwrap(out.activity.changes), in: tools.vault)
        XCTAssertEqual(text("Dune.md"), dune)
        XCTAssertEqual(text("Emma.md"), emma)
        XCTAssertEqual(text("tags/book.md"), book)
    }

    func testRefusals() throws {
        try put("tags/book.md", book)
        refused(TagToolText.schemaComputed) { try tools.run("set_tag_schema", input: ["tag": "book", "properties": [prop("Sum", "rollup", key: "sum")]]) }
        refused(TagToolText.schemaDuplicate) { try tools.run("set_tag_schema", input: ["tag": "book", "properties": [prop("Author", "text"), prop("Author again", "text", key: "author")]]) }
        refused(TagToolText.schemaKey) { try tools.run("set_tag_schema", input: ["tag": "book", "properties": [prop("Title", "text", key: "title")]]) }
        refused(TagToolText.schemaKey) { try tools.run("set_tag_schema", input: ["tag": "book", "properties": [prop("???", "text")]]) }
        refused(TagToolText.schemaRename) { try tools.run("set_tag_schema", input: ["tag": "book", "properties": [prop("Writer", "text", replaces: "ghost")]]) }
        XCTAssertThrowsError(try tools.run("set_tag_schema", input: ["tag": "book", "properties": [prop("X", "nonsense")]]))
        XCTAssertEqual(text("tags/book.md"), book)
    }

    func testComputedPropertyIsCarriedOverByKeyAndType() throws {
        let calc = "---\nkore: tag\nproperties:\n  - name: Total\n    key: total\n    type: formula\n    formula: { expression: 1 }\n---\n"
        try put("tags/calc.md", calc)
        refused(TagToolText.schemaComputed) { try tools.run("set_tag_schema", input: ["tag": "calc", "properties": [prop("Total", "text", key: "total"), prop("Other", "formula", key: "other")]]) }
        _ = try tools.run("set_tag_schema", input: ["tag": "calc", "properties": [prop("Sum", "formula", key: "total"), prop("Note", "text")]])
        let type = try XCTUnwrap(tools.vault.noteTypes().first)
        XCTAssertEqual(type.properties.map(\.key), ["total", "note"])
        // The type editor's writer quotes a bare value: the expression is kept, as text, in core's block style.
        XCTAssertTrue(text("tags/calc.md").contains("    formula:\n      expression: \"1\"\n"), text("tags/calc.md"))
        XCTAssertTrue(text("tags/calc.md").contains("name: Sum"))
    }
}
