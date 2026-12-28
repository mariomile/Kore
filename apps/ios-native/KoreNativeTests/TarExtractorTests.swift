import XCTest
@testable import Kore_Native

/// A repository's archive becomes files in the vault's folder, and nowhere else.
final class TarExtractorTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("tar-\(UUID().uuidString)/vault", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root.deletingLastPathComponent()) }

    /// One entry as `tar` writes it: a header block, then the bytes up to a whole block.
    private func entry(_ name: String, _ text: String = "", kind: Character = "0", prefix: String = "") -> Data {
        var block = [UInt8](repeating: 0, count: 512)
        func put(_ words: String, at place: Int) { block.replaceSubrange(place..<(place + words.utf8.count), with: words.utf8) }
        put(name, at: 0)
        put(String(format: "%011o", text.utf8.count), at: 124)
        put(String(kind), at: 156)
        put("ustar", at: 257)
        put(prefix, at: 345)
        return Data(block) + Data(text.utf8) + Data(count: (512 - text.utf8.count % 512) % 512)
    }

    /// Unpacks the archive in pieces of `size` bytes, as a download arrives.
    private func unpack(_ entries: Data, by size: Int) throws {
        let archive = entries + Data(count: 1024), extractor = TarExtractor(root: root)
        for start in stride(from: 0, to: archive.count, by: size) { try extractor.feed(archive.subdata(in: start..<min(start + size, archive.count))) }
        try extractor.finish()
    }

    private func files() throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: root.deletingLastPathComponent().path).filter { !$0.hasSuffix("vault") }.sorted()
    }

    private func words(_ path: String) throws -> String { try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }

    func testFilesLandWithoutTheArchivesOwnFolder() throws {
        let long = String(repeating: "a long line of a note\n", count: 60)
        for size in [1, 100, 512, 4096] {
            try unpack(entry("ada-notes-1a2b/", kind: "5") + entry("ada-notes-1a2b/Day.md", long) + entry("Empty.md", prefix: "ada-notes-1a2b/Plans"), by: size)
            XCTAssertEqual(try words("Day.md"), long, "in pieces of \(size)")
            XCTAssertEqual(try words("Plans/Empty.md"), "")
        }
    }

    func testALongNameComesFromTheEntryBeforeIt() throws {
        let name = "ada-notes-1a2b/" + String(repeating: "Città ", count: 20) + "note.md"
        let body = " path=\(name)\n", length = body.utf8.count + 3
        try unpack(entry("pax", "\(length)\(body)", kind: "x") + entry("cut short", "one") + entry("ada-notes-1a2b/b.md", "two"), by: 700)
        XCTAssertEqual(try words(String(name.dropFirst("ada-notes-1a2b/".count))), "one")
        XCTAssertEqual(try words("b.md"), "two", "the long name was the first file's alone")
    }

    func testNothingLeavesTheVaultsFolder() throws {
        try unpack(entry("ada/../../out.md", "no") + entry("/ada/../out.md", "no") + entry("ada/link", kind: "2") + entry("ada/in.md", "yes"), by: 512)
        XCTAssertEqual(try files(), ["vault/in.md"])
    }
}
