import XCTest
@testable import Kore_Native

/// The vectors search by meaning reads: a save costs what changed, and
/// nothing that goes wrong with one loses the rest.
final class MeaningFileTests: XCTestCase {
    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("a.vectors") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("meaning-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func vector(_ first: Float) -> Data {
        ([first] + [Float](repeating: 0.5, count: 511)).withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// A vault of `count` notes, saved.
    @discardableResult
    private func saved(_ count: Int) throws -> MeaningFile {
        var made = MeaningFile(kind: "contextual", notes: [:])
        for note in 0..<count { made.notes["Note \(note).md"] = .init(modified: Double(note), vector: vector(Float(note))) }
        try made.write(to: file)
        return try XCTUnwrap(MeaningFile(at: file))
    }

    private func bytes() throws -> Int { try Data(contentsOf: file).count }

    private func check(_ kept: MeaningFile, line: UInt = #line) throws {
        let read = try XCTUnwrap(MeaningFile(at: file), line: line)
        XCTAssertEqual(read.kind, kept.kind, line: line)
        XCTAssertEqual(read.notes.mapValues(\.modified), kept.notes.mapValues(\.modified), line: line)
        XCTAssertEqual(read.notes.mapValues(\.vector), kept.notes.mapValues(\.vector), line: line)
    }

    func testASaveWritesOnlyWhatChanged() throws {
        var kept = try saved(500)
        let whole = try Data(contentsOf: file)
        kept.notes["Note 7.md"] = .init(modified: 1_000, vector: vector(-7))
        kept.notes["New è.md"] = .init(modified: 1_001, vector: vector(-1))
        kept.notes["Note 8.md"] = nil
        try kept.write(to: file)
        let after = try Data(contentsOf: file)
        XCTAssertEqual(after.prefix(whole.count), whole, "what was there is not written again")
        XCTAssertLessThan(after.count - whole.count, 3 * 2_048)
        try check(kept)

        // On top of the file as it reads now, and with nothing new.
        var again = try XCTUnwrap(MeaningFile(at: file))
        again.notes["Note 8.md"] = .init(modified: 1_002, vector: vector(8))
        try again.write(to: file)
        try check(again)
        let size = try bytes()
        try XCTUnwrap(MeaningFile(at: file)).write(to: file)
        XCTAssertEqual(try bytes(), size)
    }

    /// A first build saves as it goes: each save adds its own notes.
    func testAFirstBuildWritesEachVectorOnce() throws {
        var kept = MeaningFile(kind: "contextual", notes: [:]), before = Data()
        for save in 0..<10 {
            for note in 0..<50 { kept.notes["\(save)-\(note).md"] = .init(modified: 1, vector: vector(Float(note))) }
            try kept.write(to: file)
            let now = try Data(contentsOf: file)
            XCTAssertEqual(now.prefix(before.count), before)
            before = now
            kept = try XCTUnwrap(MeaningFile(at: file))
        }
        XCTAssertEqual(kept.notes.count, 500)
    }

    /// What was replaced takes no more room than what is in use.
    func testTheFileIsWrittenWholeOnceMostOfItIsOld() throws {
        var kept = try saved(20)
        let whole = try bytes()
        for save in 0..<100 {
            kept.notes["Note \(save % 20).md"] = .init(modified: Double(100 + save), vector: vector(Float(save)))
            try kept.write(to: file)
            XCTAssertLessThan(try bytes(), whole * 5 / 2)
            try check(kept)
            kept = try XCTUnwrap(MeaningFile(at: file))
        }
    }

    /// A file as versions that wrote it whole left it: read, and a save keeps every note.
    func testAFileWrittenWholeByAnEarlierVersionIsRead() throws {
        let earlier = "S29yZVZlYzGdAAAAAAAAAGJwbGlzdDAw1AECAwQFBgkMVGtpbmRVcGF0aHNYbW9kaWZpZWRVc2l6ZXNaY29udGV4dHVhbKIHCGsAUwB1AGIALwBQAGUAcgDyAC4AbQBkVEEubWSi"
            + "CgsjQAIAAAAAAAAjP/gAAAAAAACiDQ0QDAgRFhwlKzY5UFVYYWptAAAAAAAAAQEAAAAAAAAADgAAAAAAAAAAAAAAAAAAAG8AAAAAAIBAAACgQAAAwEAAAIA/AAAAQAAAQEA="
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try XCTUnwrap(Data(base64Encoded: earlier)).write(to: file)
        var read = try XCTUnwrap(MeaningFile(at: file))
        XCTAssertEqual(read.kind, "contextual")
        XCTAssertEqual(read.notes.mapValues(\.modified), ["A.md": 1.5, "Sub/Però.md": 2.25])
        XCTAssertEqual(read.notes["Sub/Però.md"]?.vector, [Float(4), 5, 6].withUnsafeBufferPointer { Data(buffer: $0) })
        read.notes["New.md"] = .init(modified: 3, vector: vector(3))
        try read.write(to: file)
        try check(read)
    }

    /// The phone went off halfway through a save: that save is lost, the
    /// notes before it stay, and the next save puts the file right.
    func testASaveCutShortLosesNothingElse() throws {
        var kept = try saved(100)
        let whole = try Data(contentsOf: file)
        kept.notes["New.md"] = .init(modified: 5, vector: vector(5))
        try kept.write(to: file)
        let after = try Data(contentsOf: file)
        for cut in [whole.count + 3, whole.count + 40, after.count - 1] {
            try after.prefix(cut).write(to: file)
            var read = try XCTUnwrap(MeaningFile(at: file))
            XCTAssertEqual(read.notes.count, 100)
            XCTAssertEqual(read.notes["Note 9.md"]?.vector, vector(9))
            read.notes["Next.md"] = .init(modified: 6, vector: vector(6))
            try read.write(to: file)
            try check(read)
        }
    }

    /// The file is another one by now (removed, or written by someone else).
    func testAFileThatIsNotTheOneReadIsWrittenWhole() throws {
        var kept = try saved(100)
        try FileManager.default.removeItem(at: file)
        kept.notes["New.md"] = .init(modified: 5, vector: vector(5))
        try kept.write(to: file)
        try check(kept)

        // Put in its place, at the same size.
        kept = try saved(4)
        let size = try bytes()
        for note in 0..<4 { kept.notes["Note \(note).md"] = .init(modified: Double(10 + note), vector: vector(10)) }
        try MeaningFile(kind: kept.kind, notes: kept.notes).write(to: file)
        XCTAssertEqual(try bytes(), size)
        kept.notes["Note 0.md"] = .init(modified: 20, vector: vector(11))
        try kept.write(to: file)
        try check(kept)
        XCTAssertLessThan(try bytes(), size + 1_024, "written whole")
    }

    /// Many small saves are put together again: each part is a list to read.
    func testManySmallSavesArePutTogether() throws {
        var kept = try saved(1_000), whole = 0
        for save in 0..<250 {
            kept.notes["Note \(save).md"] = .init(modified: Double(2_000 + save), vector: vector(Float(save)))
            let before = try bytes()
            try kept.write(to: file)
            if try bytes() < before { whole += 1 }
            kept = try XCTUnwrap(MeaningFile(at: file))
        }
        XCTAssertEqual(whole, 1)
        try check(kept)
    }
}
