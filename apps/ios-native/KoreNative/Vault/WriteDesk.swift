import Foundation
import os

/// Where a new file waits to trade places with a note, and where the note's
/// old file lies afterwards. It is outside the vault, in the folder the system
/// keeps for this and empties by itself, or beside the note where that one can't be used.
///
/// Another app's save follows the file it opened, not its name: begun just
/// before a trade, it can land where the old file lies now, at any time after.
/// So a trade ends by taking the old file off the desk and the desk away. A
/// folder goes only when it is empty, and nothing lands in one that is gone:
/// what landed until then is the file to look at. The desk's name leads to the
/// note's own folder from then on, so a later save lands in the note, as any
/// other would.
struct WriteDesk {
    private let target: URL
    private let place: URL
    private let isBeside: Bool
    private var folder: URL
    /// Until the first trade the only file here is Kore's own new one.
    private var isTraded = false
    private static let rest = 30.0
    /// One at a time: a sync can leave hundreds together.
    private static let cleaner = DispatchQueue(label: "app.kore.desks", qos: .utility)
    static let log = Logger(subsystem: "app.kore.native", category: "writes")

    /// The new file until the trade, the note's old one after it.
    var file: URL { folder.appendingPathComponent(target.lastPathComponent) }

    /// Which file it is: another one of that name has another number.
    var node: UInt64 { Self.status(of: file).map { UInt64($0.st_ino) } ?? 0 }

    init(for target: URL) throws {
        let home = target.deletingLastPathComponent(), outside = Outside.shared.place(for: home)
        self.target = target
        isBeside = outside == nil
        place = (outside ?? home).appendingPathComponent(".kore-\(UUID().uuidString).nosync")
        folder = place.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// The desk's file and the note trade places. A disk or a sandbox that
    /// won't move files in from outside gets its desks beside the note.
    mutating func trade() -> Vault.Moved {
        let moved = Vault.move(file, target, .trade)
        switch moved {
        case .done:
            isTraded = true
            leave()
        case .refused where !isBeside, .again where !isBeside:
            Outside.shared.avoid(target.deletingLastPathComponent())
            return .again
        default: break
        }
        return moved
    }

    /// Another empty folder, to take the desk's place.
    private func fresh() throws -> URL {
        let made = place.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        return made
    }

    /// The old file, or the newest one that landed on it, moves to a desk
    /// nobody knows, and the one it lay on goes. A save caught halfway, its new
    /// file still there, fails and its app is told.
    private mutating func leave() {
        let files = FileManager.default
        guard let next = try? fresh() else { return Self.log.error("A desk stayed after a write") }
        var left = folder
        if !isBeside {
            let link = place.appendingPathComponent(UUID().uuidString)
            try? files.createSymbolicLink(at: link, withDestinationURL: target.deletingLastPathComponent())
            if Vault.move(link, folder, .trade) == .done { left = link }
        }
        folder = next
        takeDown(left, to: next.appendingPathComponent(target.lastPathComponent))
    }

    /// The desk's file, and any newer one that lands until the desk is gone,
    /// goes to the note's place.
    func giveBack() { takeDown(folder, to: target) }

    private func takeDown(_ left: URL, to place: URL) {
        for _ in 0..<100 {
            _ = rename(left.appendingPathComponent(target.lastPathComponent).path, place.path)
            stopSaves(in: left)
            if rmdir(left.path) == 0 { return }
        }
        Self.log.error("A desk stayed after a write")
    }

    /// Takes away the new files of saves that are not over yet.
    private func stopSaves(in folder: URL) {
        let name = target.lastPathComponent
        for other in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where other != name {
            unlink(folder.appendingPathComponent(other).path)
        }
    }

    /// Takes away the old file, number `checked`, once its text was looked at,
    /// and the desk with it. False when another app's save landed on it since:
    /// that is the desk's file now.
    func empty(of checked: UInt64) -> Bool {
        let closed = ClosedFolder(in: place)
        defer { closed?.remove() }
        if let closed, let taken = closed.take(file) {
            guard taken == checked else {
                closed.giveBack(to: file)
                return false
            }
            closed.discard()
        } else {
            // It is gone already, or the disk has no closed folders: a look
            // right before it goes is the best there is.
            guard [0, checked].contains(node) else { return false }
            unlink(file.path)
        }
        for _ in 0..<100 {
            if rmdir(folder.path) == 0 { return true }
            if node != 0 { return false }
            stopSaves(in: folder)
        }
        Self.log.error("A desk stayed after a write")
        return true
    }

    /// The names that lead to the note go a while later, or as Kore next runs
    /// if it is closed first (`sweep`). A file nobody looked at stays.
    func clear() {
        if !isTraded { unlink(file.path) }
        stopSaves(in: folder)
        rmdir(folder.path)
        guard !isBeside else { rmdir(place.path); return }
        try? FileManager.default.createSymbolicLink(at: folder, withDestinationURL: target.deletingLastPathComponent())
        Self.cleaner.asyncAfter(deadline: .now() + Self.rest) { [place] in Self.tidy(place) }
    }

    /// Takes away what an earlier run of Kore left in the system's folder.
    static func sweep(_ folder: URL, before: Date = Date(timeIntervalSinceNow: -10 * rest)) {
        for run in inside(folder) {
            let desks = inside(run).filter { $0.lastPathComponent.hasPrefix(".kore-") }
            for desk in desks {
                guard let made = (try? FileManager.default.attributesOfItem(atPath: desk.path))?[.modificationDate] as? Date, made < before else { continue }
                tidy(desk)
            }
            if !desks.isEmpty { rmdir(run.path) }
        }
    }

    /// Only names and empty folders, closed ones too: a file there may be
    /// another app's text.
    private static func tidy(_ desk: URL) {
        for one in inside(desk) {
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: one.path)) != nil { unlink(one.path); continue }
            chmod(one.path, 0o700)
            for inner in inside(one) { rmdir(inner.path) }
            rmdir(one.path)
        }
        rmdir(desk.path)
    }

    private static func inside(_ url: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).map(url.appendingPathComponent)
    }

    /// The system's folder for each disk, asked for once: it makes a new one
    /// at every ask.
    final class Outside: @unchecked Sendable {
        static let shared = Outside()
        private let lock = NSLock()
        /// Nil for a disk that takes no files from outside the note's folder.
        private var places: [UInt64: URL?] = [:]

        func place(for home: URL) -> URL? {
            guard let disk = WriteDesk.disk(of: home) else { return nil }
            lock.lock()
            defer { lock.unlock() }
            if let known = places[disk] { return known }
            let made = try? FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: home, create: true)
            guard let made else { return nil }
            // Where the system keeps none on that disk, it makes one in the
            // open, in the note's folder or beside it.
            let there = made.resolvingSymlinksInPath().deletingLastPathComponent().path, near = home.resolvingSymlinksInPath()
            guard WriteDesk.disk(of: made) == disk, there != near.path, there != near.deletingLastPathComponent().path else {
                try? FileManager.default.removeItem(at: made)
                places[disk] = .some(nil)
                return nil
            }
            places[disk] = made
            WriteDesk.cleaner.async { WriteDesk.sweep(made.deletingLastPathComponent()) }
            return made
        }

        func avoid(_ home: URL) {
            guard let disk = WriteDesk.disk(of: home) else { return }
            lock.lock()
            defer { lock.unlock() }
            places[disk] = .some(nil)
        }

        /// For tests: every disk is asked again.
        func forget() {
            lock.lock()
            defer { lock.unlock() }
            places = [:]
        }
    }

    private static func disk(of url: URL) -> UInt64? {
        status(of: url).map { UInt64(truncatingIfNeeded: $0.st_dev) }
    }

    private static func status(of url: URL) -> stat? {
        var found = stat()
        return stat(url.path, &found) == 0 ? found : nil
    }
}

/// A folder no path leads into, for as long as it holds a file: the one around
/// it lets nobody through, and only who opened it before that still reaches in.
/// No system call removes a file by its number, and in any other folder another
/// app's save could land on the file between the look at its number and its removal.
struct ClosedFolder {
    private let outer: URL
    private let inner: URL
    private let opened: Int32
    private static let name = "file"

    init?(in place: URL) {
        outer = place.appendingPathComponent(UUID().uuidString)
        inner = outer.appendingPathComponent("closed")
        guard (try? FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)) != nil else { return nil }
        opened = open(inner.path, O_RDONLY | O_DIRECTORY)
        guard opened >= 0, chmod(outer.path, 0) == 0 else {
            if opened >= 0 { close(opened) }
            rmdir(inner.path)
            rmdir(outer.path)
            return nil
        }
    }

    /// Moves `file` in, whichever file has that name by then: its number, or
    /// nil when it can't be moved.
    func take(_ file: URL) -> UInt64? {
        guard renameat(AT_FDCWD, file.path, opened, Self.name) == 0 else { return nil }
        var found = stat()
        return fstatat(opened, Self.name, &found, 0) == 0 ? UInt64(found.st_ino) : 0
    }

    /// Puts it back, unless a newer one has its place.
    func giveBack(to file: URL) {
        if Vault.systemMove(Self.name, in: opened, to: file.path, .ifFree) != 0, errno == EEXIST { discard() }
    }

    func discard() { unlinkat(opened, Self.name, 0) }

    /// It closes itself before the one around it opens, so nothing lands in it
    /// on its way out. One that still holds a file stays, and can be read.
    func remove() {
        fchmod(opened, 0)
        close(opened)
        chmod(outer.path, 0o700)
        if rmdir(inner.path) != 0 { chmod(inner.path, 0o700) }
        rmdir(outer.path)
    }
}
