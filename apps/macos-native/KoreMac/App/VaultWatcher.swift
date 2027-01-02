import AppKit
import CoreServices

/// The vault folder as other apps change it: Claude Code, Codex, Obsidian,
/// the Kore app, a `git pull`. One FSEvents stream for the whole vault (as
/// Tauri's watcher), never a timer per open note. Kore Native's own writes
/// (saves, Kore Cloud pulls) are marked by FSEvents and skipped: those
/// already tell the app what they wrote.
///
/// On launch it also squares the list with the disk: the list may come from
/// Tauri's `.kore/index.sqlite`, which stops when Tauri does, so notes added,
/// removed or changed since its last write are read again (Native vs Tauri
/// report 2026-12-15, point 3).
@MainActor
final class VaultWatcher {
    private let store: VaultStore
    private let root: String
    private var stream: FSEventStreamRef?
    private var listening: NSObjectProtocol?
    private var waking: NSObjectProtocol?
    /// What other apps changed and the list has yet to take in.
    private var waiting: (changed: Set<String>, removed: Set<String>) = ([], [])
    private var taking: Task<Void, Never>?
    /// Between two changes of the list while another app goes on writing:
    /// each one draws the lists and reads the open note's backlinks again.
    private static let rest: Duration = .seconds(1)

    init(store: VaultStore) {
        self.store = store
        root = store.vault.root.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// The stream holds this object's bare address, so it must stop first:
    /// left running, macOS went on calling a watcher that was gone.
    isolated deinit { stop() }

    func start() {
        guard stream == nil else { return }
        // Every "this note changed on disk" (this watcher, a Kore Cloud pull)
        // refreshes its row, tags and links in the list.
        // One of a batch the list already took in is not read twice.
        listening = NotificationCenter.default.addObserver(forName: .koreNoteChangedOnDisk, object: nil, queue: .main) { [store] note in
            guard let path = note.object as? String, note.userInfo?["listed"] as? Bool != true else { return }
            MainActor.assumeIsolated { store.noteChangedOnDisk(path) }
        }
        // FSEvents can drop what changed while the Mac slept (a sync tool or
        // a pull that ran on wake): one full pass squares it (Tauri's wake.rs).
        waking = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.reconcile() }
            }
        }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<VaultWatcher>.fromOpaque(info).takeUnretainedValue()
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            let events = (0..<count).map { (list[$0], flags[$0]) }
            MainActor.assumeIsolated { watcher.handle(events) }
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagMarkSelf
            | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot)
        guard let made = FSEventStreamCreate(nil, callback, &context, [root] as CFArray,
                                             FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, flags) else { return }
        FSEventStreamSetDispatchQueue(made, .main)
        FSEventStreamStart(made)
        stream = made
    }

    func stop() {
        if let listening { NotificationCenter.default.removeObserver(listening); self.listening = nil }
        if let waking { NSWorkspace.shared.notificationCenter.removeObserver(waking); self.waking = nil }
        taking?.cancel()
        taking = nil
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func handle(_ events: [(String, FSEventStreamEventFlags)]) {
        var changed: Set<String> = [], removed: Set<String> = [], files: Set<String> = [], folders: Set<String> = []
        var rescan = false, spooled = false
        let inbox = root + "/" + CaptureInbox.folder + "/"
        for (absolute, flag) in events {
            if flag & FSEventStreamEventFlags(kFSEventStreamEventFlagOwnEvent) != 0 { continue }
            // The capture host spools into `.kore/inbox`, hidden from the rest.
            if absolute.hasPrefix(inbox), absolute.hasSuffix(".json") { spooled = true; continue }
            if flag & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged) != 0 { rescan = true; continue }
            guard let path = relative(absolute) else { continue }
            let isDirectory = flag & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir) != 0
            let moved = flag & FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemRemoved) != 0
            if isDirectory {
                // A folder moved or deleted carries every note under it.
                if moved { rescan = true; folders.insert(path) }
                continue
            }
            let exists = FileManager.default.fileExists(atPath: absolute)
            if VaultPath.isNote(path) {
                if exists { changed.insert(path) } else { removed.insert(path) }
            } else {
                files.insert(path)
            }
        }
        if spooled { NotificationCenter.default.post(name: .koreCaptureSpooled, object: nil) }
        apply(changed: changed, removed: removed, files: files, rescan: rescan)
        // The notes are told apart in there; a page can be about a file or a folder too.
        store.onTakenAway?(files.union(folders).map { Departure(path: $0) })
    }

    private func apply(changed: Set<String>, removed: Set<String>, files: Set<String>, rescan: Bool) {
        if !files.isEmpty {
            NotificationCenter.default.post(name: .koreFilesChangedOnDisk, object: Array(files))
            // Another app's attachment edits go up as this app's own do.
            for path in files { Vault.wrote(store.vault.url(for: path)) }
        }
        // An open note shows its change now; a rescan doesn't say which changed.
        for path in EditorSession.openPaths where rescan || changed.contains(path) {
            NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path, userInfo: ["listed": true])
        }
        if rescan || changed.count + removed.count > 50 {
            // A big batch (a pull, a branch switch): the list read once, then
            // squared with the disk, since the index it reads may be behind.
            // The list read again no longer has what the batch took away.
            let listed = store.filed.map(\.path)
            Task {
                await store.load()
                await reconcile(listed: listed)
                Routines.shared.events.localChange()
            }
            return
        }
        takeIn(changed: changed, removed: removed)
    }

    /// The list takes the first change in at once, then all that came
    /// meanwhile together, a `rest` apart.
    private func takeIn(changed: Set<String>, removed: Set<String>) {
        guard !changed.isEmpty || !removed.isEmpty else { return }
        waiting.changed.subtract(removed)
        waiting.changed.formUnion(changed)
        waiting.removed.subtract(changed)
        waiting.removed.formUnion(removed)
        guard taking == nil else { return }
        taking = Task { [weak self] in
            while !Task.isCancelled, await self?.takeInWaiting() == true { try? await Task.sleep(for: Self.rest) }
        }
    }

    /// False once nothing waits: the next change starts over.
    private func takeInWaiting() async -> Bool {
        let (changed, removed) = waiting
        guard !changed.isEmpty || !removed.isEmpty else { taking = nil; return false }
        waiting = ([], [])
        await announce(changed: changed, removed: removed)
        store.onTakenAway?(removed.map { Departure(path: $0) })
        return true
    }

    /// The list changes once for all of them, read off the main thread. Kore
    /// Cloud, the editor showing a note and every other reader then hear each
    /// one, a few at a time so no turn of the main thread grows long.
    private func announce(changed: Set<String>, removed: Set<String>) async {
        guard !changed.isEmpty || !removed.isEmpty else { return }
        await store.notesChangedOnDisk(changed.sorted(), removed: Array(removed))
        store.onLocalChange?(Array(changed.union(removed)))
        for (i, path) in changed.sorted().enumerated() {
            // Another app wrote it: automations watching its type may run.
            NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path, userInfo: ["listed": true, RoutineEvents.arrivedKey: true])
            if i % 8 == 7 { await Task.yield() }
        }
    }

    /// Vault-relative, or nil for Kore's and other apps' own folders
    /// (`.kore`, `.git`, `.obsidian`, `.trash`) and anything outside.
    private func relative(_ absolute: String) -> String? {
        let path = (absolute as NSString).standardizingPath
        guard path.hasPrefix(root + "/") else { return nil }
        let rel = String(path.dropFirst(root.count + 1))
        guard !rel.split(separator: "/").contains(where: { $0.hasPrefix(".") }) else { return nil }
        return rel
    }

    // MARK: Launch

    /// What changed on disk since the list was read, when asked (the vault's
    /// folder came back, a wake from sleep). At launch the index has already
    /// caught up with the disk as it listed the notes. Only file dates are
    /// read (no text) and off the main thread. `listed`: the notes there were
    /// before the list was read again.
    func reconcile(listed: [String] = []) async {
        let known = Dictionary(store.filed.map { ($0.path, $0.modified) }, uniquingKeysWith: { a, _ in a })
        let rootURL = store.vault.root
        let disk = await Task.detached(priority: .utility) { () -> [String: Date] in
            let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
            guard let walker = FileManager.default.enumerator(at: rootURL, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [:] }
            let prefix = rootURL.resolvingSymlinksInPath().standardizedFileURL.path + "/"
            var found: [String: Date] = [:]
            for case let url as URL in walker where url.pathExtension == "md" {
                let full = url.resolvingSymlinksInPath().standardizedFileURL.path
                guard full.hasPrefix(prefix), let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
                found[String(full.dropFirst(prefix.count))] = values.contentModificationDate ?? .distantPast
            }
            return found
        }.value
        guard !disk.isEmpty else { return }
        let removed = Set(known.keys.filter { disk[$0] == nil })
        // A second of slack: the index stamps what it read, the disk may round.
        let changed = Set(disk.compactMap { path, date in
            guard VaultPath.isNote(path) else { return nil }
            guard let listed = known[path] else { return path }
            return date.timeIntervalSince(listed) > 1 ? path : nil
        } as [String])
        print("[kore-native] reconcile changed=\(changed.count) removed=\(removed.count)")
        await announce(changed: changed, removed: removed)
        // Also the open notes: the lists leave the templates out.
        let gone = removed.union(listed).union(EditorSession.openPaths).filter { disk[$0] == nil }
        store.onTakenAway?(gone.map { Departure(path: $0) })
    }
}
