import Foundation

/// The vectors search by meaning compares, on disk: parts one after the
/// other, each a list of notes, then their floats. The floats are read in
/// place from the mapped file, so thousands of notes take no memory until a
/// search looks. A save adds a part with what changed, and a later part wins:
/// one edited note costs its own few KB, not every other note's again.
struct MeaningFile: Codable {
    struct Entry: Codable {
        var modified: Double
        /// Its floats as they are on disk.
        var vector: Data
    }

    var kind: String
    var notes: [String: Entry]
    /// The file these notes were read from; nil when they came from none.
    private var source: Source?

    private enum CodingKeys: CodingKey { case kind, notes }

    private struct Source {
        let url: URL
        /// Which file it was: one written whole is another, even at the same size.
        let number: Int?
        var size = 0
        var parts = 0
        var notes: [String: Entry] = [:]
    }

    init(kind: String, notes: [String: Entry]) {
        self.kind = kind
        self.notes = notes
    }

    private struct List: Codable {
        var kind: String
        var paths: [String] = []
        var modified: [Double] = []
        var sizes: [Int] = []
        /// Notes an earlier part has and this one takes out.
        var gone: [String]?
    }

    private static let mark = Data("KoreVec1".utf8)
    /// The mark, then the list's length.
    private static let head = mark.count + 8
    /// Past these many parts the file is written whole: each one is a list to read.
    private static let mostParts = 200

    /// The next place a float can stand on.
    private static func aligned(_ offset: Int) -> Int { (offset + 15) / 16 * 16 }

    /// Nil when there is no such file, or its first part is not whole. A later
    /// part that is not whole is a save cut short: what comes before it counts.
    init?(at url: URL) {
        // Asked before the read: a file put in its place meanwhile is not this one.
        let number = Self.stamp(of: url)?.number
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        var source = Source(url: url, number: number), kind: String?
        while let part = Self.readPart(of: data, at: source.size, into: &source.notes) {
            kind = part.kind
            source.size = part.end
            source.parts += 1
        }
        guard let kind else { return nil }
        self.init(kind: kind, notes: source.notes)
        self.source = source
    }

    private static func stamp(of url: URL) -> (number: Int, size: Int)? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let number = attributes[.systemFileNumber] as? NSNumber, let size = attributes[.size] as? NSNumber else { return nil }
        return (number.intValue, size.intValue)
    }

    /// Reads the part at `start` into `notes`: the model it is from, and where it ends.
    private static func readPart(of data: Data, at start: Int, into notes: inout [String: Entry]) -> (kind: String, end: Int)? {
        guard data.count - start >= head, data[start..<(start + mark.count)] == mark else { return nil }
        let listed = start + head
        let count = data[(start + mark.count)..<listed].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard count <= UInt64(data.count - listed), let list = try? PropertyListDecoder().decode(List.self, from: data.subdata(in: listed..<(listed + Int(count)))),
              list.paths.count == list.modified.count, list.paths.count == list.sizes.count else { return nil }
        var offset = aligned(listed + Int(count))
        let floats = offset
        for size in list.sizes {
            guard size >= 0, offset <= data.count, size <= data.count - offset else { return nil }
            offset += size
        }
        for path in list.gone ?? [] { notes[path] = nil }
        notes.reserveCapacity(list.paths.count)
        offset = floats
        for (index, path) in list.paths.enumerated() {
            let size = list.sizes[index]
            notes[path] = Entry(modified: list.modified[index], vector: data[offset..<(offset + size)])
            offset += size
        }
        return (list.kind, aligned(offset))
    }

    /// As it was kept up to 0.3.50.
    init?(plist url: URL) {
        guard let data = try? Data(contentsOf: url), let stored = try? PropertyListDecoder().decode(Self.self, from: data) else { return nil }
        self = stored
    }

    /// Adds what changed since these notes were read from `url`; the whole
    /// file when they were not, or when most of it would be old.
    func write(to url: URL) throws {
        if let source, source.url == url, source.parts < Self.mostParts,
           let now = Self.stamp(of: url), now.number == source.number, now.size == source.size {
            let changed = notes.filter { source.notes[$0.key]?.modified != $0.value.modified }
            let gone = source.notes.keys.filter { notes[$0] == nil }
            if changed.isEmpty, gone.isEmpty { return }
            let part = try Self.makePart(kind: kind, changed, gone: gone)
            if source.size + part.count <= 2 * notes.values.reduce(0, { $0 + $1.vector.count }) {
                let file = try FileHandle(forWritingTo: url)
                defer { try? file.close() }
                try file.seekToEnd()
                return try file.write(contentsOf: part)
            }
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // In place of the old file, never over it: its floats may still be read.
        try Self.makePart(kind: kind, notes, gone: nil).write(to: url, options: .atomic)
    }

    private static func makePart(kind: String, _ notes: [String: Entry], gone: [String]?) throws -> Data {
        var list = List(kind: kind, gone: gone)
        for (path, entry) in notes {
            list.paths.append(path)
            list.modified.append(entry.modified)
            list.sizes.append(entry.vector.count)
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let listed = try encoder.encode(list), start = aligned(head + listed.count)
        let size = aligned(start + list.sizes.reduce(0, +))
        var data = Data(capacity: size)
        data.append(mark)
        data.append(contentsOf: (0..<8).map { UInt8(truncatingIfNeeded: UInt64(listed.count) >> (8 * $0)) })
        data.append(listed)
        data.append(Data(count: start - data.count))
        for path in list.paths { if let vector = notes[path]?.vector { data.append(vector) } }
        data.append(Data(count: size - data.count))
        return data
    }
}
