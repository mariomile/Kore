import XCTest
@testable import Kore_Native

/// The order of the types, in `.kore.json` beside the pins.
final class TypeOrderTests: XCTestCase {
    private var root: URL!
    private var file: URL { root.appendingPathComponent(".kore.json") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("types-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("tags"), withIntermediateDirectories: true)
        for tag in ["book", "person", "project", "trip"] { try add(tag) }
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func add(_ tag: String) throws {
        try "---\nkore: tag\n---\n# \(tag)\n".write(to: root.appendingPathComponent("tags/\(tag).md"), atomically: true, encoding: .utf8)
    }

    private func write(_ json: String) throws { try json.write(to: file, atomically: true, encoding: .utf8) }
    private var listed: [String] { Vault(root: root).noteTypes().map(\.key) }

    func testWithNoOrderTheyGoByName() {
        XCTAssertEqual(listed, ["book", "person", "project", "trip"])
    }

    func testTheVaultsOrderIsKeptAndTheOthersFollowByName() throws {
        try write(#"{"typeOrder":["trip","Person","gone","trip",3]}"#)
        XCTAssertEqual(listed, ["trip", "person", "book", "project"], "one it no longer has, twice or no word at all is passed over")
        try add("album")
        XCTAssertEqual(listed, ["trip", "person", "album", "book", "project"], "a new one joins the ones without a place")
    }

    func testAMoveKeepsTheRestOfTheFile() throws {
        try write(#"{"pinned":[{"type":"book"}],"theme":"ink"}"#)
        try TypeOrder.move("trip", onto: "person", among: Vault(root: root).noteTypes(), root: root)
        XCTAssertEqual(listed, ["book", "trip", "person", "project"])
        XCTAssertEqual(VaultPin.load(root: root).map(\.id), ["type:book"])
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("ink"))
    }

    func testAMoveStartsFromWhatAnotherDeviceLeft() throws {
        let types = Vault(root: root).noteTypes()
        try write(#"{"typeOrder":["trip","project","person","book"]}"#)
        try TypeOrder.move("book", onto: "project", among: types, root: root)
        XCTAssertEqual(listed, ["trip", "book", "project", "person"])
    }

    func testAMoveOntoNothingChangesNothing() {
        let types = Vault(root: root).noteTypes()
        XCTAssertEqual(TypeOrder.moved("trip", onto: "gone", in: types).map(\.key), types.map(\.key))
        XCTAssertEqual(TypeOrder.moved("trip", onto: "trip", in: types).map(\.key), types.map(\.key))
        XCTAssertEqual(TypeOrder.moved("book", onto: "trip", in: types).map(\.key), ["person", "project", "trip", "book"], "down as up, it takes the row's place")
    }

    @MainActor func testTheStoreShowsAMoveAtOnceAndWritesThemInTurn() async throws {
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.loadOrganization()
        store.moveType("trip", onto: "book")
        store.moveType("project", onto: "trip")
        XCTAssertEqual(store.types.map(\.key), ["project", "trip", "book", "person"])
        await store.pinWrites.last?.value
        XCTAssertEqual(listed, ["project", "trip", "book", "person"])
    }

    @MainActor func testAPinDraggedOverATypeLeavesTheOrderAlone() async throws {
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.loadOrganization()
        store.moveType("folder:Active", onto: "book")
        XCTAssertNil(store.pinWrites.last, "nothing queued")
        XCTAssertFalse(((try? String(contentsOf: file, encoding: .utf8)) ?? "").contains("typeOrder"))
    }

    @MainActor func testTypesReadAgainKeepAMoveStillBeingWritten() async throws {
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.loadOrganization()
        store.moveType("trip", onto: "book")
        await store.reloadTypes()
        XCTAssertEqual(store.types.map(\.key), ["trip", "book", "person", "project"])
    }
}
