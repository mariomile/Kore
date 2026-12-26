import XCTest
@testable import Kore_Native

/// OCR assets and semantic exclusions keep the Kore app's files and rules
/// (asset-description.ts, embeddings/exclusions.ts).
@MainActor final class AssetOCRTests: XCTestCase {
    func testOnlyAssetsFolderImagesAndPDFs() {
        XCTAssertTrue(AssetOCR.isEligible("assets/scan.PDF"))
        XCTAssertTrue(AssetOCR.isEligible("assets/a/b.png"))
        XCTAssertFalse(AssetOCR.isEligible("attachments/b.png"))
        XCTAssertFalse(AssetOCR.isEligible("assets/b.png.kore.md"))
        XCTAssertFalse(AssetOCR.isEligible("assets/song.mp3"))
    }

    func testPrivateOrUnshownAssetsAreNeverRead() {
        let notes = [(path: "a.md", text: "![[shown.png]] ![[both.png]]"),
                     (path: "b.md", text: "---\nprivate: true\n---\n![[secret.png]] ![[both.png]] ![](assets/my%20scan.png)")]
        let verdicts = AssetOCR.classify(["assets/shown.png", "assets/secret.png", "assets/both.png", "assets/lonely.png", "assets/my scan.png"], notes: notes)
        XCTAssertEqual(verdicts["assets/shown.png"], .send)
        XCTAssertEqual(verdicts["assets/secret.png"], .privateNote)
        XCTAssertEqual(verdicts["assets/both.png"], .privateNote)
        XCTAssertEqual(verdicts["assets/lonely.png"], .unreferenced)
        XCTAssertEqual(verdicts["assets/my scan.png"], .privateNote)
    }

    func testDescriptionFileMatchesTheKoreApps() {
        let data = Data("hello".utf8)
        // sha256 of "aGVsbG8=", the base64 the Kore app hashes.
        XCTAssertEqual(AssetOCR.sourceHash(data), "333d6b3a3c1f5db6c9bdda5939b136986d170f4649172a68368d54ecb44c2ff2")
        let file = AssetOCR.description(source: "assets/My scan: 2.png", hash: "abc", size: 5, body: "Total 42", at: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(file, "---\nkoreAsset: true\nsource: \"assets/My scan: 2.png\"\nsourceHash: abc\nsourceSize: 5\nprovider: apple\nmodel: vision\ngeneratedAt: 1970-01-01T00:00:00.000Z\n---\nTotal 42\n")
        XCTAssertEqual(AssetOCR.managedHash(file), "abc")
        XCTAssertNil(AssetOCR.managedHash("---\ntitle: mine\n---\nhand written\n"))
        XCTAssertNil(AssetOCR.managedHash("no frontmatter"))
    }

    func testSemanticExclusionsLiveInTheVaultFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try #"{"pinned":[{"folder":"daily"}],"semantic":{"other":1}}"#.write(to: root.appendingPathComponent(".kore.json"), atomically: true, encoding: .utf8)
        try SemanticExclusions.setExcluded(["/Journal/", "Archive", "Archive", " "], root: root)
        XCTAssertEqual(SemanticExclusions.excluded(root: root), ["Archive", "Journal"])
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent(".kore.json"))) as? [String: Any])
        XCTAssertNotNil(file["pinned"])
        XCTAssertEqual((file["semantic"] as? [String: Any])?["other"] as? Int, 1)
        XCTAssertTrue(SemanticExclusions.isExcluded("Journal/x.md", ["Journal"]))
        XCTAssertFalse(SemanticExclusions.isExcluded("Journals/x.md", ["Journal"]))
    }
}
