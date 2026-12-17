import XCTest
@testable import Kore_Native

/// Pasted links & files make the cards Tauri's resource-collection.ts makes,
/// under the same names, so a card is one card whichever Kore pasted it.
final class PastedResourcesTests: XCTestCase {
    private var vault: Vault!

    override func setUpWithError() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-resources-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        vault = Vault(root: root)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: vault.root) }

    func testTheCardNameIsTaurisHash() {
        // node: sha256("false:link:" + new URL("HTTPS://Example.COM").href)
        XCTAssertEqual(PastedResources.target("HTTPS://Example.COM"), "https://example.com/")
        XCTAssertEqual(PastedResources.hash("false:link:https://example.com/"), "6a0edd9fc8d67ce91fc2abc8541db1643652147279c4a3e08e9914c30a2026ff")
        // node: sha256(size + ":" + sha256(bytes)) for one chunk.
        XCTAssertEqual(PastedResources.identity(of: Data("hello".utf8)), "aab21e37a90dd73efb74b6dcfa4e546ccd5031c04612fe913cc76f68f56c0b27")
        XCTAssertNil(PastedResources.target("https://me:pw@example.com"))
        XCTAssertNil(PastedResources.target("see https://example.com"))
    }

    func testALinkCardKeepsEveryNoteItWasPastedIn() throws {
        let path = "notes/resource-x.md"
        try PastedResources.saveCard(path, .link, target: "https://example.com/", title: "example.com",
                                     origin: .init(source: "notes/A [draft].md", isPrivate: false), in: vault)
        try PastedResources.saveCard(path, .link, target: "https://example.com/", title: "example.com",
                                     origin: .init(source: "B.md", isPrivate: false), in: vault)
        let card = try vault.read(path)
        let day = String(ISO8601DateFormatter().string(from: .now).prefix(10))
        XCTAssertEqual(card, """
        ---
        resourceTarget: https://example.com/
        url: https://example.com/
        savedAt: \(day)
        sources:
          - "[[notes/A draft]]"
          - "[[B]]"
        ---
        # example.com

        #link

        [example.com](https://example.com/)

        """)
        XCTAssertTrue(try vault.read("tags/link.md").hasPrefix("---\nkore: tag\nproperties:\n  - name: URL\n    key: url\n    type: url\n"))
    }

    func testTheSameFileIsSavedOnce() throws {
        UserDefaults.standard.set(true, forKey: PastedResources.Kind.pdf.key)
        defer { UserDefaults.standard.removeObject(forKey: PastedResources.Kind.pdf.key) }
        var stored = 0
        let store: (Data, String) throws -> String = { data, name in
            stored += 1
            return try self.vault.keepAsset(data, named: name)
        }
        let origin = PastedResources.Origin(source: "A.md", isPrivate: true)
        let first = PastedResources.save(Data("%PDF-1".utf8), named: "Plan.pdf", from: origin, in: vault, store: store)
        let again = PastedResources.save(Data("%PDF-1".utf8), named: "Plan copy.pdf", from: .init(source: "B.md", isPrivate: true), in: vault, store: store)
        XCTAssertEqual(first, "assets/Plan.pdf")
        XCTAssertEqual(again, first)
        XCTAssertEqual(stored, 1)
        let name = PastedResources.hash("true:file:" + PastedResources.identity(of: Data("%PDF-1".utf8)))
        let card = try vault.read("notes/resource-\(name).md")
        XCTAssertTrue(card.contains("files:\n  - assets/Plan.pdf\n"))
        XCTAssertTrue(card.contains("private: true\n"))
        XCTAssertTrue(card.contains("\n#pdf\n\n[Plan.pdf](assets/Plan.pdf)\n"))
    }

    func testOffAPasteIsJustAPaste() {
        UserDefaults.standard.removeObject(forKey: PastedResources.Kind.image.key)
        let saved = PastedResources.save(Data([1]), named: "image.png", from: .init(source: "A.md", isPrivate: false), in: vault) { _, _ in "assets/pasted-1.png" }
        XCTAssertEqual(saved, "assets/pasted-1.png")
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.url(for: "notes").path))
    }

    func testThePageTitleReplacesTheHostOnce() {
        let card = "---\nurl: https://a.com/\n---\n# a.com\n\n#link\n\n[a.com](https://a.com/)\n"
        let titled = PastedResources.retitled(card, from: "a.com", to: "A [great] page")
        XCTAssertEqual(titled, "---\nurl: https://a.com/\n---\n# A great page\n\n#link\n\n[A great page](https://a.com/)\n")
        XCTAssertEqual(PastedResources.retitled(titled, from: "a.com", to: "Other"), titled)
        XCTAssertEqual(PastedResources.appendingSection(titled, heading: "Page Text", text: "Words."), titled + "\n## Page Text\n\nWords.\n")
    }
}
