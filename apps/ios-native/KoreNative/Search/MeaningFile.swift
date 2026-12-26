import Foundation

/// The vectors search by meaning compares, on disk: a list of the notes, then
/// their floats one after the other. The floats are read in place from the
/// mapped file, so thousands of notes take no memory until a search looks.
struct MeaningFile: Codable {
    struct Entry: Codable {
        var modified: Double
        /// Its floats as they are on disk.
        var vector: Data
    }

    var kind: String
    var notes: [String: Entry]

    init(kind: String, notes: [String: Entry]) {
        self.kind = kind
        self.notes = notes
    }

    private struct List: Codable {
        var kind: String
        var paths: [String] = []
        var modified: [Double] = []
        var sizes: [Int] = []
    }

    private static let mark = Data("KoreVec1".utf8)
    /// The mark, then the list's length.
    private static let head = mark.count + 8

    /// Where the floats start: past the list, on a boundary a float can stand on.
    private static func start(afterList count: Int) -> Int { (head + count + 15) / 16 * 16 }

    /// Nil when there is no such file, or it is not whole.
    init?(at url: URL) {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count >= Self.head, data.starts(with: Self.mark) else { return nil }
        let count = data[Self.mark.count..<Self.head].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard count <= UInt64(data.count - Self.head), let list = try? PropertyListDecoder().decode(List.self, from: data.subdata(in: Self.head..<(Self.head + Int(count)))),
              list.paths.count == list.modified.count, list.paths.count == list.sizes.count else { return nil }
        self.init(kind: list.kind, notes: [:])
        notes.reserveCapacity(list.paths.count)
        var offset = Self.start(afterList: Int(count))
        for (index, path) in list.paths.enumerated() {
            let size = list.sizes[index]
            guard size >= 0, offset <= data.count, size <= data.count - offset else { return nil }
            notes[path] = Entry(modified: list.modified[index], vector: data[offset..<(offset + size)])
            offset += size
        }
    }

    /// As it was kept up to 0.3.50.
    init?(plist url: URL) {
        guard let data = try? Data(contentsOf: url), let stored = try? PropertyListDecoder().decode(Self.self, from: data) else { return nil }
        self = stored
    }

    func write(to url: URL) throws {
        var list = List(kind: kind)
        for (path, entry) in notes {
            list.paths.append(path)
            list.modified.append(entry.modified)
            list.sizes.append(entry.vector.count)
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let listed = try encoder.encode(list), start = Self.start(afterList: listed.count)
        var data = Data(capacity: start + list.sizes.reduce(0, +))
        data.append(Self.mark)
        data.append(contentsOf: (0..<8).map { UInt8(truncatingIfNeeded: UInt64(listed.count) >> (8 * $0)) })
        data.append(listed)
        data.append(Data(count: start - data.count))
        for path in list.paths { if let vector = notes[path]?.vector { data.append(vector) } }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // In place of the old file, never over it: its floats may still be read.
        try data.write(to: url, options: .atomic)
    }
}
