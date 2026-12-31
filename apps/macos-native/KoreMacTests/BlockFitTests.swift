import SwiftUI
import XCTest
@testable import Kore_Native

/// A type's board, calendar or timeline in a note is as tall as what it draws,
/// and the note knows that height before it draws it again: nothing under it moves.
@MainActor final class BlockFitTests: XCTestCase {
    private static let trip = """
        ---
        kore: tag
        properties:
          - name: Stage
            key: stage
            type: select
            options: [Next, Done]
          - name: Day
            key: day
            type: date
        views:
          - id: lanes
            name: By stage
            view: board
            group: stage
          - id: days
            name: Days
            view: calendar
          - id: line
            name: Line
            view: timeline
        ---
        # trip

        """

    private var root: URL!
    private var store: VaultStore!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("block-fit-\(UUID().uuidString)")
        try write("tags/trip.md", Self.trip)
        for (name, stage) in [("Lamp oil", "Next"), ("Boathouse", "Next"), ("Harbour map", "Done")] {
            try write("\(name).md", "---\ntags: [trip]\nstage: \(stage)\nday: 2026-12-10\n---\n# \(name)\n")
        }
        store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
    }

    override func tearDown() async throws {
        VaultIndex.forget(root)
        try FileManager.default.removeItem(at: root)
    }

    private func write(_ path: String, _ text: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Every height the block asks its line for while it is drawn once.
    private func asked(_ fence: CollectionFence) async throws -> [CGFloat] {
        var asked: [CGFloat] = []
        let actions = EmbedActions(edit: {}, write: { _ in nil })
        let card = CollectionEmbedCard(written: fence, actions: actions) { asked.append($0) }
            .environment(store).environment(MacSession.current ?? MacSession())
        let window = LiveWindow.make(card, size: NSSize(width: 760, height: 600), in: self)
        try await LiveWindow.live(1)
        window.close()
        return asked
    }

    func testABlockOpensAtTheHeightItIsDrawnAt() async throws {
        // Its own view name, so no earlier run has drawn it on this Mac.
        for saved in ["lanes", "days", "line"] {
            let fence = try XCTUnwrap(CollectionFence.parse("tag: trip\nsaved: \(saved)\ntitle: \(UUID().uuidString)"))
            let drawn = try await asked(fence)
            let last = try XCTUnwrap(drawn.last, saved)
            XCTAssertEqual(MacEmbedBlock.height(fence, in: store), last, accuracy: 0.5, "\(saved): a note opened again gives the block its room")
            let again = try await asked(fence)
            XCTAssertEqual(again, [last], "\(saved): and drawing it asks for no other")
            if saved != "days" { XCTAssertLessThan(last, 340, "\(saved): it ends with its three notes") }
        }
    }
}
