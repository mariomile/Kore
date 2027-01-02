import Foundation
import os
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

    /// Changes a note that is there, from the text it holds now. The same
    /// text writes nothing.
    @discardableResult
    func edit(_ path: String, _ next: (String) throws -> String) throws -> NoteChange {
        try write(path) { onDisk in
            guard let onDisk else { throw CocoaError(.fileReadNoSuchFile) }
            return try next(onDisk)
        }
    }

    /// The same for a note that may not be there yet (nil), which it makes.
    /// Returns what this very write found and left, never what another writer
    /// added after it.
    @discardableResult
    func write(_ path: String, _ next: (String?) throws -> String) throws -> NoteChange {
        var done = NoteChange(path: path, before: nil, after: "")
        try change(path) { onDisk in
            done = NoteChange(path: path, before: onDisk, after: try next(onDisk))
            return done.isEmpty ? nil : done.after
        }
        return done
    }

    // MARK: Writers outside Kore

    /// Another app wrote the file after it was read. Its text is in place and
    /// nothing else was written: whoever read it decides again (`deciding`).
    struct WrittenMeanwhile: Error {}

    /// How many times a write starts again from what another app wrote
    /// meanwhile, before it fails and is tried later.
    private static let rounds = 5

    /// `writing`, for a `body` that reads the file, decides and writes it with
    /// `put` or `trash(_:ifStill:)`: run again from the start when another app
    /// wrote the file meanwhile. So it keeps nothing before its write.
    static func deciding<Result>(_ target: URL, _ body: () throws -> Result) throws -> Result {
        try writing(target) {
            for _ in 0..<rounds {
                do { return try body() } catch is WrittenMeanwhile {}
            }
            throw CocoaError(.fileWriteFileExists)
        }
    }

    /// The same, by vault path.
    func deciding<Result>(_ path: String, _ body: () throws -> Result) throws -> Result {
        try Self.deciding(url(for: path), body)
    }

    /// Writes `text` over the note that held `read`, or as a new one when
    /// there was none (nil). Throws `WrittenMeanwhile`, with the file as the
    /// other app left it, when it holds something else by now.
    static func put(_ text: String, at target: URL, over read: String?) throws {
        guard let read else { return try create(Data(text.utf8), at: target) }
        let bytes = Data(read.utf8)
        // The text decides only when the bytes differ: a file can open with a
        // byte order mark, which the text read from it doesn't have.
        try replace(target, isStill: { try Data(contentsOf: $0) == bytes || existingText($0)?.utf8.elementsEqual(read.utf8) == true }) {
            try text.write(to: $0, atomically: true, encoding: .utf8)
        }
    }

    /// The same for any file.
    static func put(_ data: Data, at target: URL, over read: Data?) throws {
        guard let read else { return try create(data, at: target) }
        try replace(target, isStill: { try Data(contentsOf: $0) == read }) { try data.write(to: $0, options: .atomic) }
    }

    private static func beside(_ target: URL) -> URL {
        target.deletingLastPathComponent().appendingPathComponent(".kore-\(UUID().uuidString).nosync")
    }

    /// A new file, whole or not at all, and never over one that is there. Its
    /// folder may not exist yet: a day's first keystroke creates both.
    private static func create(_ data: Data, at target: URL) throws {
        let files = FileManager.default, new = beside(target)
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if present(target) { throw WrittenMeanwhile() }
        defer { try? files.removeItem(at: new) }
        try data.write(to: new)
        switch move(new, target, .ifFree) {
        case .done: return
        case .taken, .again: throw WrittenMeanwhile()
        case .notHere:
            do { try data.write(to: target, options: .withoutOverwriting) } catch CocoaError.fileWriteFileExists { throw WrittenMeanwhile() }
        case .gone, .refused: throw CocoaError(.fileWriteNoPermission)
        }
    }

    /// Another app takes no turn. So the new file and the old one trade places
    /// in one step, and only then is the old one looked at: whatever was
    /// written until that step is in it, and goes back if it is not what this
    /// write started from.
    private static func replace(_ given: URL, isStill: (URL) throws -> Bool, _ write: (URL) throws -> Void) throws {
        let target = given.resolvingSymlinksInPath()
        var desk = try WriteDesk(for: target)
        defer { desk.clear() }
        try write(desk.file)
        keepMarks(of: target, on: desk.file)
        var here = try Data(contentsOf: desk.file)
        switch desk.trade() {
        case .done: break
        case .gone, .again: throw WrittenMeanwhile()
        case .notHere:
            guard try isStill(target) else { throw WrittenMeanwhile() }
            // The one way left, with no look at what it replaces.
            WriteDesk.log.notice("A file in iCloud Drive, or on a disk that can't swap, was written with a plain rename")
            guard renamed(desk.file, to: target) else { throw CocoaError(.fileWriteUnknown) }
            return
        case .taken, .refused: throw CocoaError(.fileWriteNoPermission)
        }
        let old = desk.node
        if (try? isStill(desk.file)) == true, desk.empty(of: old) { return }
        // The newest text goes back, also one written as they traded again.
        for _ in 0..<rounds {
            let theirs = try? Data(contentsOf: desk.file)
            switch desk.trade() {
            case .done:
                let mine = desk.node
                guard let theirs, let next = try? Data(contentsOf: desk.file), next != here || !desk.empty(of: mine) else { throw WrittenMeanwhile() }
                here = theirs
            case .gone:
                // Their text takes the empty place, never a new file's.
                try? FileManager.default.moveItem(at: desk.file, to: target)
                throw WrittenMeanwhile()
            default: continue
            }
        }
        // Theirs is never the one to go: this write is decided again.
        desk.giveBack()
        throw WrittenMeanwhile()
    }

    enum Way { case trade, ifFree }
    enum Moved { case done, gone, taken, again, notHere, refused }

    /// Two files trade names, or `one` takes a name nothing has, in one step.
    /// Not every disk can, and a file in iCloud Drive is left to a plain
    /// rename, which iCloud follows.
    static func move(_ one: URL, _ other: URL, _ way: Way) -> Moved {
        guard !other.path.contains("/Mobile Documents/") else { return .notHere }
        if systemMove(one.path, to: other.path, way) == 0 { return .done }
        return switch errno {
        case ENOENT: .gone
        case EEXIST: .taken
        case ENOTSUP, EINVAL, ENOSYS: canMove(other, way) ? .again : .notHere
        default: .refused
        }
    }

    /// The system's own call. `folder` is an open one that `one` is a name in.
    static func systemMove(_ one: String, in folder: Int32 = AT_FDCWD, to other: String, _ way: Way) -> Int32 {
        #if canImport(Darwin)
        return renameatx_np(folder, one, AT_FDCWD, other, UInt32(way == .trade ? RENAME_SWAP : RENAME_EXCL))
        #else
        return renameat2(folder, one, AT_FDCWD, other, way == .trade ? 2 : 1)
        #endif
    }

    /// Whether the disk says it can: then a refusal was of the moment, never a
    /// reason for a plain rename, which could go over another app's text.
    private static func canMove(_ url: URL, _ way: Way) -> Bool {
        #if canImport(Darwin)
        let values = try? url.deletingLastPathComponent().resourceValues(forKeys: [.volumeSupportsSwapRenamingKey, .volumeSupportsExclusiveRenamingKey])
        return (way == .trade ? values?.volumeSupportsSwapRenaming : values?.volumeSupportsExclusiveRenaming) == true
        #else
        return false
        #endif
    }

    /// The new file keeps the old one's permissions, the day it was created
    /// and, on Apple's systems, its tags and other marks.
    private static func keepMarks(of target: URL, on new: URL) {
        #if canImport(Darwin)
        _ = copyfile(target.path, new.path, nil, copyfile_flags_t(COPYFILE_ACL | COPYFILE_XATTR))
        #endif
        guard let old = try? FileManager.default.attributesOfItem(atPath: target.path) else { return }
        try? FileManager.default.setAttributes(old.filter { [.posixPermissions, .creationDate].contains($0.key) }, ofItemAtPath: new.path)
    }
}
