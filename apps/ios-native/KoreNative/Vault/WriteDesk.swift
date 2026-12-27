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
        case .done: leave()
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
        let name = target.lastPathComponent
        folder = next
        for _ in 0..<100 {
            _ = rename(left.appendingPathComponent(name).path, file.path)
            for other in (try? files.contentsOfDirectory(atPath: left.path)) ?? [] where other != name {
                unlink(left.appendingPathComponent(other).path)
            }
            if rmdir(left.path) == 0 { return }
        }
        Self.log.error("A desk stayed after a write")
    }

    /// The old file goes at once, the names that lead to the note a while
    /// later, or as Kore next runs if it is closed first (`sweep`).
    func clear() {
        let files = FileManager.default
        try? files.removeItem(at: folder)
        guard !isBeside else { try? files.removeItem(at: place); return }
        try? files.createSymbolicLink(at: folder, withDestinationURL: target.deletingLastPathComponent())
        Self.cleaner.asyncAfter(deadline: .now() + Self.rest) { [place] in
            try? FileManager.default.removeItem(at: place)
        }
    }

    /// Takes away what an earlier run of Kore left in the system's folder. Only
    /// names and empty folders: a file there may be another app's text.
    static func sweep(_ folder: URL, before: Date = Date(timeIntervalSinceNow: -10 * rest)) {
        let files = FileManager.default
        func inside(_ url: URL) -> [URL] {
            ((try? files.contentsOfDirectory(atPath: url.path)) ?? []).map(url.appendingPathComponent)
        }
        for run in inside(folder) {
            let desks = inside(run).filter { $0.lastPathComponent.hasPrefix(".kore-") }
            for desk in desks {
                guard let made = (try? files.attributesOfItem(atPath: desk.path))?[.modificationDate] as? Date, made < before else { continue }
                for name in inside(desk) where (try? files.destinationOfSymbolicLink(atPath: name.path)) != nil { unlink(name.path) }
                rmdir(desk.path)
            }
            if !desks.isEmpty { rmdir(run.path) }
        }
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
