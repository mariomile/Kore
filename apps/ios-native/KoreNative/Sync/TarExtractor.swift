import Foundation

/// Writes a tar stream's files under a folder as the bytes arrive. Reads the
/// ustar and pax forms GitHub writes (long names in a pax `path` record).
final class TarExtractor {
    struct Unwritable: LocalizedError {
        let name: String
        var errorDescription: String? { "Couldn’t write \(name)." }
    }

    private enum State {
        case header
        case file(FileHandle?, remaining: Int, padding: Int)
        /// A pax or GNU long-name entry: its text names the next entry.
        case meta(kind: UInt8, remaining: Int, padding: Int, text: Data)
        case skip(Int)
    }

    private let root: URL
    private var state = State.header
    private var buffer = Data()
    private var longName: String?

    init(root: URL) { self.root = root }

    /// Takes the next bytes, in pieces of any size, and writes what they complete.
    func feed(_ data: Data) throws {
        buffer.append(data)
        while try step() {}
    }

    /// Closes the file still open. A stream that ends early is not reported.
    func finish() throws {
        if case .file(let handle, _, _) = state { try handle?.close() }
    }

    /// Takes the next `count` bytes off the buffer.
    private func take(_ count: Int) -> Data {
        let taken = Data(buffer.prefix(count))
        buffer = Data(buffer.dropFirst(count))
        return taken
    }

    /// One move of the state machine; false when it needs more bytes.
    private func step() throws -> Bool {
        switch state {
        case .header:
            guard buffer.count >= 512 else { return false }
            let block = [UInt8](take(512))
            guard block.contains(where: { $0 != 0 }) else { return true }
            let size = Self.octal(block[124..<136])
            let kind = block[156]
            var name = Self.string(block[0..<100])
            if block[257..<262] == [0x75, 0x73, 0x74, 0x61, 0x72] {
                let prefix = Self.string(block[345..<500])
                if !prefix.isEmpty { name = prefix + "/" + name }
            }
            let padding = (512 - size % 512) % 512
            switch kind {
            case UInt8(ascii: "x"), UInt8(ascii: "L"):
                state = .meta(kind: kind, remaining: size, padding: padding, text: Data())
            case UInt8(ascii: "0"), 0:
                let target = longName ?? name
                longName = nil
                state = .file(try open(target), remaining: size, padding: padding)
            case UInt8(ascii: "5"):
                let target = longName ?? name
                longName = nil
                if let url = destination(target) { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
                state = .skip(size + padding)
            default:
                longName = nil
                state = .skip(size + padding)
            }
            return true
        case .file(let handle, let remaining, let padding):
            guard remaining > 0 else {
                try handle?.close()
                state = .skip(padding)
                return true
            }
            guard !buffer.isEmpty else { return false }
            let piece = take(min(remaining, buffer.count))
            try handle?.write(contentsOf: piece)
            state = .file(handle, remaining: remaining - piece.count, padding: padding)
            return true
        case .meta(let kind, let remaining, let padding, var text):
            guard remaining > 0 else {
                if let name = Self.longName(kind: kind, text: text) { longName = name }
                state = .skip(padding)
                return true
            }
            guard !buffer.isEmpty else { return false }
            let piece = take(min(remaining, buffer.count))
            text.append(piece)
            state = .meta(kind: kind, remaining: remaining - piece.count, padding: padding, text: text)
            return true
        case .skip(let remaining):
            guard remaining > 0 else {
                state = .header
                return true
            }
            guard !buffer.isEmpty else { return false }
            let piece = take(min(remaining, buffer.count))
            state = .skip(remaining - piece.count)
            return true
        }
    }

    /// Where an entry goes: under `root`, without the archive's first folder.
    /// Nil for the folder itself and for any path that tries to leave `root`.
    private func destination(_ entry: String) -> URL? {
        let parts = entry.split(separator: "/", omittingEmptySubsequences: true).dropFirst()
        guard !parts.isEmpty, !parts.contains(".."), !parts.contains(".") else { return nil }
        return parts.reduce(root) { $0.appendingPathComponent(String($1)) }
    }

    private func open(_ entry: String) throws -> FileHandle? {
        guard let url = destination(entry) else { return nil }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw Unwritable(name: url.lastPathComponent)
        }
        return try FileHandle(forWritingTo: url)
    }

    private static func string(_ bytes: ArraySlice<UInt8>) -> String {
        String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }

    private static func octal(_ bytes: ArraySlice<UInt8>) -> Int {
        Int(string(bytes).trimmingCharacters(in: .whitespaces), radix: 8) ?? 0
    }

    /// `path` from a pax record block (`<length> path=<name>\n`), or the GNU long name.
    private static func longName(kind: UInt8, text: Data) -> String? {
        if kind == UInt8(ascii: "L") { return String(decoding: text.prefix { $0 != 0 }, as: UTF8.self) }
        var rest = text[...]
        while !rest.isEmpty {
            guard let space = rest.firstIndex(of: 0x20), let length = Int(String(decoding: rest[rest.startIndex..<space], as: UTF8.self)),
                  length > 0, length <= rest.count else { return nil }
            let record = rest.prefix(length)
            let body = String(decoding: record[record.index(after: space)...], as: UTF8.self).trimmingCharacters(in: .newlines)
            if body.hasPrefix("path=") { return String(body.dropFirst(5)) }
            rest = rest.dropFirst(length)
        }
        return nil
    }
}
