#if canImport(Darwin)
import Foundation
import Observation

/// Follows a file outside the vault while its page is open: another app's
/// write, a move to the Trash, a lock. The vault's own watcher never sees
/// these files.
@MainActor
@Observable
final class OutsideWatch {
    enum State: Equatable { case writable, readOnly, gone }

    let file: OutsideFile
    private(set) var state: State
    /// Goes up when the file on disk is not the one the page read.
    private(set) var revision = 0

    /// The file held open, so its bytes can still be read once it is deleted.
    @ObservationIgnored private var held: FileHandle?
    @ObservationIgnored private var sources: [DispatchSourceFileSystemObject] = []
    @ObservationIgnored private var seen: Stamp?
    @ObservationIgnored private var queued = false

    /// What tells one version of a file from the next.
    private struct Stamp: Equatable {
        let id: UInt64
        let size: UInt64
        let modified: Date?
    }

    init(_ file: OutsideFile) {
        self.file = file
        state = Self.state(of: file)
        seen = Self.stamp(of: file)
        follow()
    }

    deinit { for source in sources { source.cancel() } }

    /// The file's bytes, also when it is gone from its folder.
    func contents() -> Data? {
        if let data = try? Data(contentsOf: file.url) { return data }
        guard let held, (try? held.seek(toOffset: 0)) != nil else { return nil }
        return try? held.readToEnd()
    }

    /// Looks at the disk again: after an event, and as Kore comes back to
    /// the front (a network folder sends no events).
    func check() {
        let now = Self.state(of: file)
        if state != now { state = now }
        let stamp = Self.stamp(of: file)
        guard let stamp, stamp != seen else { return }
        let replaced = stamp.id != seen?.id
        seen = stamp
        if replaced { follow() }
        revision += 1
    }

    /// An app that saves by swapping the file leaves its old one watched, so
    /// the folder is watched too, and the new file taken from there.
    private func follow() {
        for source in sources { source.cancel() }
        sources = [watch(file.url, [.write, .extend, .attrib, .delete, .rename]), watch(file.folder, [.write])].compactMap { $0 }
        if let handle = try? FileHandle(forReadingFrom: file.url) { held = handle }
    }

    private func watch(_ url: URL, _ events: DispatchSource.FileSystemEvent) -> DispatchSourceFileSystemObject? {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: events, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.checkSoon() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }

    /// One look for the burst of events a save makes, once it has settled.
    private func checkSoon() {
        guard !queued else { return }
        queued = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.queued = false
            self?.check()
        }
    }

    private static func state(of file: OutsideFile) -> State {
        guard file.exists else { return .gone }
        return FileManager.default.isWritableFile(atPath: file.url.path) ? .writable : .readOnly
    }

    private static func stamp(of file: OutsideFile) -> Stamp? {
        guard let facts = try? FileManager.default.attributesOfItem(atPath: file.url.path) else { return nil }
        return Stamp(id: (facts[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0,
                     size: (facts[.size] as? NSNumber)?.uint64Value ?? 0,
                     modified: facts[.modificationDate] as? Date)
    }
}
#endif
