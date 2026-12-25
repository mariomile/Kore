import SwiftUI
import XCTest
@testable import Kore_Native

/// A note's properties stay inside the page whatever they hold: a value wider
/// than the screen used to push the whole panel past both edges.
@MainActor
final class PropertiesWidthTests: XCTestCase {
    private static let head = """
    ---
    type: episode
    agent: grok-bot
    date: 2026-12-16
    started: 2026-12-16T08:32:41Z
    ended: 2026-12-16T08:33:02Z
    duration_min: 0
    by: user
    touched: "[[Home Plan]]"
    description: \(String(repeating: "A long account of what the agent did. ", count: 9))
    runs: ["2026-12-16T08:32:41Z grok-bot append_to_note Notes/Home/Home Plan.md with three new lines", short]
    url: https://example.com/\(String(repeating: "segment", count: 20))
    ---
    """

    func testAWideValueStaysOnThePage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("width-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            VaultIndex.forget(root)
            try? FileManager.default.removeItem(at: root)
        }
        let store = VaultStore(vault: Vault(root: root), id: root.lastPathComponent)
        let type = NoteType(tag: "episode", key: "episode", icon: nil, folder: nil, summary: nil,
                            properties: [SchemaProperty(name: "Runs", key: "runs", type: "multiselect", options: [], target: nil)], path: "tags/episode.md")
        // The narrowest iPhone, zoomed and not, and the one the app is checked on.
        for width: CGFloat in [320, 375, 402] {
            for typed in [false, true] {
                for folded in [false, true] {
                    let model = NoteChromeModel()
                    model.fileTypes = typed ? [type] : []
                    model.head = typed ? Self.head.replacingOccurrences(of: "type: episode", with: "tags: [episode]") : Self.head
                    model.propertiesFolded = folded
                    XCTAssertGreaterThan(model.fields.count, 9)
                    let host = UIHostingController(rootView: NoteHeader(folder: "", model: model).environment(store))
                    let size = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
                    XCTAssertLessThanOrEqual(size.width, width, "typed \(typed), folded \(folded), \(width) pt")
                    let whole = UIHostingController(rootView: NoteFieldList(model: model, types: model.types, unfolded: true).environment(store))
                    XCTAssertLessThanOrEqual(whole.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).width, width, "every group open, typed \(typed), \(width) pt")
                }
            }
        }
    }

    /// With every field empty and folded, two quiet lines show and no empty card.
    func testNoCardWhenEveryFieldIsEmpty() {
        let type = NoteType(tag: "company", key: "company", icon: nil, folder: nil, summary: nil,
                            properties: [SchemaProperty(name: "Site", key: "site", type: "text", options: [], target: nil)], path: "tags/company.md")
        func height(_ head: String) -> CGFloat {
            let model = NoteChromeModel()
            model.fileTypes = [type]
            model.head = head
            return UIHostingController(rootView: NoteFieldList(model: model, types: [type])).sizeThatFits(in: CGSize(width: 402, height: CGFloat.greatestFiniteMagnitude)).height
        }
        XCTAssertEqual(height("---\ntags: [company]\n---\n"), 88, accuracy: 1)
        XCTAssertGreaterThan(height("---\ntags: [company]\nsite: dusk.example\n---\n"), 100)
    }
}
