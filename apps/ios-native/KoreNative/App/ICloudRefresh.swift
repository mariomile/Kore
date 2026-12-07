import Foundation
import Observation

/// Keeps an iCloud vault fresh while the app is open, as Tauri's
/// `useICloudRefresh` does. iOS lands the files of other devices behind the
/// app's back and does not download them until asked, so: on open the pending
/// notes are requested; on every return to the app they are requested again
/// and the list is read once more; while some are still coming the count is
/// polled (never asked again) and the list reloads the moment it reaches zero.
/// Notes come first, and pictures only once the notes are in, so a first sync
/// does not put thousands of downloads under the first read of the folder.
@MainActor
@Observable
final class ICloudRefresh {
    /// Notes still to download from iCloud, as of the last look.
    private(set) var pending = 0
    private(set) var checking = false
    private(set) var checkedAt: Date?

    @ObservationIgnored private let store: VaultStore
    @ObservationIgnored private let root: URL
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var lastRun = Date.distantPast

    /// A return to the app and its focus event arrive together: one refresh.
    private static let dedupe: TimeInterval = 1.5
    private static let pollFloor = 1.0
    private static let pollCeiling = 4.0
    /// Give up polling after this long (a slow link): what landed is read,
    /// and the next return to the app tries again.
    private static let pollLimit: TimeInterval = 20

    init(store: VaultStore, root: URL) {
        self.store = store
        self.root = root
    }

    /// The vault just opened: it was read from the disk already, so only ask.
    func start() {
        lastRun = .now
        run(reconcile: false)
    }

    /// Back in the foreground.
    func resume() {
        guard Date.now.timeIntervalSince(lastRun) >= Self.dedupe else { return }
        lastRun = .now
        run(reconcile: true)
    }

    /// The Vault page's Check now.
    func refreshNow() {
        lastRun = .now
        run(reconcile: true)
    }

    /// Backgrounded or closed: no work while suspended. The next return starts over.
    func stop() {
        task?.cancel()
        task = nil
        lastRun = .distantPast
        checking = false
    }

    private func run(reconcile: Bool) {
        task?.cancel()
        let root = self.root
        task = Task {
            checking = true
            defer { checking = false }
            let waiting = await Task.detached(priority: .userInitiated) { ICloudDownloads.pending(in: root, nudge: true, notesOnly: true) }.value
            guard !Task.isCancelled else { return }
            pending = waiting
            checkedAt = .now
            if reconcile { await reload() }
            if waiting > 0 {
                await poll()
            } else {
                requestRest()
            }
        }
    }

    private func poll() async {
        let started = Date.now
        let root = self.root
        var attempt = 0
        while !Task.isCancelled {
            let delay = min(Self.pollFloor * pow(2, Double(attempt)), Self.pollCeiling)
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            let left = await Task.detached(priority: .utility) { ICloudDownloads.pending(in: root, nudge: false, notesOnly: true) }.value
            guard !Task.isCancelled else { return }
            pending = left
            checkedAt = .now
            if left == 0 {
                await reload()
                requestRest()
                return
            }
            if Date.now.timeIntervalSince(started) >= Self.pollLimit {
                await reload()
                return
            }
            attempt += 1
        }
    }

    /// Notes and pictures: fire and forget, nothing waits for them.
    private func requestRest() {
        let root = self.root
        Task.detached(priority: .background) { _ = ICloudDownloads.pending(in: root, nudge: true, notesOnly: false) }
    }

    private func reload() async {
        await store.load()
        if store.tasks != nil { await store.loadTasks() }
    }
}
