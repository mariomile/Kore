import Foundation
#if canImport(Glibc)
import Glibc

@_silgen_name("renameat2")
private func renameat2(_: Int32, _: UnsafePointer<CChar>, _: Int32, _: UnsafePointer<CChar>, _: UInt32) -> Int32
#endif

/// The system's `rename`: `Vault` has one of its own, for notes.
private func renamed(_ one: URL, to other: URL) -> Bool { rename(one.path, other.path) == 0 }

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
        var text = ""
        try change(path) { onDisk in
            guard let onDisk else { throw CocoaError(.fileReadNoSuchFile) }
            text = try next(onDisk)
            return text == onDisk ? nil : text
        }
        return text
    }

    // MARK: Writers outside Kore

    /// How many times a write starts again from what another app wrote
    /// meanwhile, before it fails and is tried later.
    static let rounds = 5

    /// Puts `text` in place of a note that held `read`. False, with the file
    /// as the other app left it, when it holds something else by now.
    static func replace(_ target: URL, holding read: String, with text: String) throws -> Bool {
        try replace(target, isStill: { try existingText($0)?.utf8.elementsEqual(read.utf8) == true }) {
            try text.write(to: $0, atomically: true, encoding: .utf8)
        }
    }

    /// The same for any file.
    static func replace(_ target: URL, holding read: Data, with data: Data) throws -> Bool {
        try replace(target, isStill: { try Data(contentsOf: $0) == read }) { try data.write(to: $0, options: .atomic) }
    }

    /// Another app takes no turn. So the new file and the old one trade places
    /// in one step, and only then is the old one looked at: whatever was
    /// written until that step is in it, and goes back if it is not what this
    /// write started from.
    private static func replace(_ given: URL, isStill: (URL) throws -> Bool, _ write: (URL) throws -> Void) throws -> Bool {
        let target = given.resolvingSymlinksInPath(), files = FileManager.default
        let beside = target.deletingLastPathComponent().appendingPathComponent(".kore-\(UUID().uuidString).nosync")
        defer { try? files.removeItem(at: beside) }
        try write(beside)
        keepMarks(of: target, on: beside)
        var here = try Data(contentsOf: beside)
        switch trade(beside, target) {
        case .done: break
        case .gone: return false
        case .notHere:
            guard try isStill(target) else { return false }
            guard renamed(beside, to: target) else { throw CocoaError(.fileWriteUnknown) }
            return true
        case .refused: throw CocoaError(.fileWriteNoPermission)
        }
        if (try? isStill(beside)) == true { return true }
        // The newest text goes back, also one written as they traded again.
        for _ in 0..<rounds {
            let theirs = try? Data(contentsOf: beside)
            guard trade(beside, target) == .done else {
                // Gone meanwhile: their text takes the empty place, never a new file's.
                try? files.moveItem(at: beside, to: target)
                break
            }
            guard let theirs, try Data(contentsOf: beside) != here else { break }
            here = theirs
        }
        return false
    }

    private enum Trade { case done, gone, notHere, refused }

    /// Two files trade names in one step. Not every disk can, and a file in
    /// iCloud Drive is left to a plain rename, which iCloud follows.
    private static func trade(_ one: URL, _ other: URL) -> Trade {
        guard !other.path.contains("/Mobile Documents/") else { return .notHere }
        #if canImport(Darwin)
        let result = renamex_np(one.path, other.path, UInt32(RENAME_SWAP))
        #else
        let result = renameat2(AT_FDCWD, one.path, AT_FDCWD, other.path, 2)
        #endif
        if result == 0 { return .done }
        return switch errno {
        case ENOENT: .gone
        case ENOTSUP, EINVAL, ENOSYS: .notHere
        default: .refused
        }
    }

    /// The new file keeps the old one's permissions and, on Apple's systems, its tags.
    private static func keepMarks(of target: URL, on new: URL) {
        #if canImport(Darwin)
        _ = copyfile(target.path, new.path, nil, copyfile_flags_t(COPYFILE_ACL | COPYFILE_XATTR))
        #endif
        if let mode = try? FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] {
            try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: new.path)
        }
    }
}
