import XCTest
@testable import Kore_Native

final class NoteLinkIndexTests: XCTestCase {
    func testListOrderWinsAcrossAllSpellings() {
        let first = NoteSummary(path: "Plans/Phase.2.MD", title: "Next steps", preview: "", modified: .now,
                                folder: "Plans", aliases: ["Départ", "Roadmap"])
        let second = NoteSummary(path: "Other/Roadmap.md", title: "Roadmap", preview: "", modified: .now, folder: "Other")
        let index = NoteLinkIndex([first, second])
        for spelling in ["plans/phase.2.md", "plans/phase.2", "phase.2", "next steps", "départ", "roadmap"] {
            XCTAssertEqual(index[spelling], 0, spelling)
        }
        XCTAssertEqual(index["other/roadmap"], 1)
        XCTAssertNil(index["phase"])
    }

    @MainActor func testLookupTracksInsertedNotesAndVaultChanges() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { VaultIndex.forget(root); try? FileManager.default.removeItem(at: root) }
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        let lookup = NoteLinkLookup()
        let first = try XCTUnwrap(store.createLinkedNote("First"))
        XCTAssertEqual(lookup.note("first", in: store)?.path, first.path)
        await Task.yield()
        let second = try XCTUnwrap(store.createLinkedNote("Second"))
        XCTAssertEqual(lookup.note("first", in: store)?.path, first.path)
        XCTAssertEqual(lookup.note("second", in: store)?.path, second.path)
        let empty = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        XCTAssertNil(lookup.note("first", in: empty))
        XCTAssertEqual(lookup.note("first", in: store)?.path, first.path)
    }

    func testPreviewStripsTitleAndLimitsBodyToEightLines() {
        let source = "---\ntags: [test]\n---\n# Header\n\n- [[Page|Start]]\n" + (2...20).map(String.init).joined(separator: "\n")
        XCTAssertEqual(LinkPeek.opening(source), "Start\n2\n3\n4\n5\n6\n7\n8")
    }
}
