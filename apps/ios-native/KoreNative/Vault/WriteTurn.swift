import Foundation

/// A file has many writers: the editor's saves, sync, a ticked task, a
/// capture, an agent. Each reads it, decides and writes it whole, so one that
/// read before another wrote would put the old text back. Every writer holds
/// the file's turn from its read to its write, and the second one starts from
/// what the first one wrote.
///
/// One turn per file, so nobody waits for a note they don't touch. Taken
/// again by its own thread, for a writer built on another. Never held across
/// an `await`: fetch first, then take the turn, read and write.
final class WriteTurns: @unchecked Sendable {
    static let shared = WriteTurns()

    private final class Turn {
        let lock = NSRecursiveLock()
        /// Who holds it or waits for it: the last one out drops it.
        var writers = 0
    }

    private let table = NSLock()
    private var turns: [String: Turn] = [:]

    /// Runs `body` with the turn of every file in `urls`: two for a move,
    /// always taken in one order, so two moves never wait for each other.
    func hold<Result>(_ urls: [URL], _ body: () throws -> Result) rethrows -> Result {
        let keys = Set(urls.map(Self.key)).sorted()
        let held = table.withLock {
            keys.map { key in
                let turn = turns[key] ?? Turn()
                turn.writers += 1
                turns[key] = turn
                return turn
            }
        }
        for turn in held { turn.lock.lock() }
        defer {
            for turn in held.reversed() { turn.lock.unlock() }
            table.withLock {
                for (key, turn) in zip(keys, held) {
                    turn.writers -= 1
                    if turn.writers == 0 { turns[key] = nil }
                }
            }
        }
        return try body()
    }

    /// One file on an iPhone's or a Mac's disk whatever its capitals or accents' spelling.
    private static func key(_ url: URL) -> String {
        url.standardizedFileURL.path.precomposedStringWithCanonicalMapping.lowercased()
    }
}

extension Vault {
    /// Runs `body` as the only writer of these files (`WriteTurns`).
    static func writing<Result>(_ urls: URL..., body: () throws -> Result) rethrows -> Result {
        try WriteTurns.shared.hold(urls, body)
    }

    /// The same, by vault path.
    func writing<Result>(_ paths: String..., body: () throws -> Result) rethrows -> Result {
        try WriteTurns.shared.hold(paths.map(url(for:)), body)
    }

    /// Changes a note that is there, from the text it holds now. Returns
    /// what it holds after; the same text writes nothing.
    @discardableResult
    func edit(_ path: String, _ next: (String) throws -> String) throws -> String {
        try writing(path) {
            let onDisk = try read(path)
            let text = try next(onDisk)
            if text != onDisk {
                try text.write(to: url(for: path), atomically: true, encoding: .utf8)
                Vault.wrote(url(for: path))
            }
            return text
        }
    }
}
