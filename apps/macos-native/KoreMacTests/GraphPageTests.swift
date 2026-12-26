import SwiftUI
import XCTest
@testable import Kore_Native

/// The map takes the tags' colours whenever they are read: as the first page
/// at launch it is drawn from the list of notes, before their tags are.
@MainActor final class GraphPageTests: XCTestCase {
    func testAMapDrawnBeforeTheTagsTakesTheirColours() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("graph-page-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        for name in ["Quay", "Pier", "Mole"] {
            try "---\ntags: [harbour]\n---\n# \(name)\n\n[[Quay]]\n".write(to: root.appendingPathComponent(name + ".md"), atomically: true, encoding: .utf8)
        }
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
        store.noteTags = [:]
        let page = GraphPage().background(MacTokens.surface).environment(store).environment(MacSession.current ?? MacSession())
        let window = LiveWindow.make(page, size: NSSize(width: 800, height: 600), in: self)
        let host = try XCTUnwrap(window.contentView)
        try await LiveWindow.live(2)
        XCTAssertEqual(try reds(in: host), 0, "no tag is read yet: every note is grey")

        await store.loadOrganization()
        XCTAssertEqual(store.noteTags["Quay.md"], ["harbour"])
        try await LiveWindow.live(1)
        XCTAssertGreaterThan(try reds(in: host), 20, "the notes and the legend take the first tag's red")
    }

    /// How many sampled points of `view` are drawn in the first tag's red.
    private func reds(in view: NSView) throws -> Int {
        let map = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: map)
        var found = 0
        for column in stride(from: 0, to: map.pixelsWide, by: 2) {
            for row in stride(from: 0, to: map.pixelsHigh, by: 2) {
                guard let ink = map.colorAt(x: column, y: row)?.usingColorSpace(.sRGB) else { continue }
                if ink.redComponent > ink.greenComponent + 0.3, ink.redComponent > ink.blueComponent + 0.3 { found += 1 }
            }
        }
        return found
    }
}
