import XCTest
@testable import Kore_Native

@MainActor
final class MonthZoomTests: XCTestCase {
    func testGridFillsItsBoundsAndGapsDoNotHover() {
        let size = CGSize(width: 825, height: 610)
        for rows in 4...6 {
            let grid = MonthTileGrid(size: size, rows: rows)
            XCTAssertEqual(grid.tile.width * 7 + 6 * MacTokens.space2, size.width, accuracy: 0.001)
            XCTAssertEqual(grid.tile.height * CGFloat(rows) + CGFloat(rows - 1) * MacTokens.space2, size.height, accuracy: 0.001)
            XCTAssertEqual(grid.index(at: CGPoint(x: 1, y: 1)), 0)
            XCTAssertEqual(grid.index(at: CGPoint(x: 824, y: 609)), rows * 7 - 1)
            XCTAssertNil(grid.index(at: CGPoint(x: grid.tile.width + 2, y: 1)))
            XCTAssertNil(grid.index(at: CGPoint(x: 1, y: grid.tile.height + 2)))
            XCTAssertNil(grid.index(at: CGPoint(x: -1, y: 1)))
            XCTAssertNil(grid.index(at: CGPoint(x: 1, y: size.height + 1)))
        }
    }

    func testReopeningSharesDigestsUntilTheVaultChanges() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("daily"), withIntermediateDirectories: true)
        defer { VaultIndex.forget(root); try? FileManager.default.removeItem(at: root) }
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        let day = Calendar.current.startOfDay(for: .now)
        let path = store.daily.path(for: day)
        let file = root.appendingPathComponent(path)
        let cache = MonthDigestCache()
        try "First entry".write(to: file, atomically: true, encoding: .utf8)
        let first = await cache.read(day, in: store)
        XCTAssertEqual(first[day]?.preview, "First entry")
        XCTAssertEqual(cache.cached(day, in: store), first)
        try "Edited entry".write(to: file, atomically: true, encoding: .utf8)
        let reopened = await cache.read(day, in: store)
        XCTAssertEqual(reopened, first, "A second open in the same revision does not scan the files again")
        store.reloadDaily()
        XCTAssertNil(cache.cached(day, in: store))
        let updated = await cache.read(day, in: store)
        XCTAssertEqual(updated[day]?.preview, "Edited entry")
        let other = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        other.reloadDaily()
        XCTAssertNil(cache.cached(day, in: other), "Different stores can share a revision but never previews")
    }
}
