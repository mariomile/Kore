import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#endif

/// Kore Cloud on this iPhone: pairing with the Mac's QR code, and the vault
/// kept in two-way sync while the app is open (vault-sync.ts). A save goes up
/// `pushDelay` after the last keystroke; other writers' changes arrive the
/// moment Kore Cloud's live channel announces them, with polling as the
/// safety net. Nothing syncs until the user connects this iPhone.
@MainActor
@Observable
final class KoreCloudSync {
    enum Status: Equatable {
        case off
        case syncing
        case synced(Date)
        /// Not reachable: no network, or the Worker did not answer.
        case offline(String)
        /// Kore Cloud answered with an error.
        case failed(String)
        case paused(CloudSyncEngine.Paused)
        /// Paired, but the open vault is in iCloud Drive: nothing syncs until
        /// the notes move to this iPhone. iOS evicts iCloud files at any
        /// time, and a note not on disk must never read as a deleted one.
        case needsDeviceVault
    }

    private(set) var access: CloudAccess?
    private(set) var status: Status = .off
    private(set) var notesInSync = 0
    /// What the running cycle is on, while one runs.
    private(set) var step: SyncStep?

    @ObservationIgnored private let store: VaultStore
    @ObservationIgnored private var engine: CloudSyncEngine?
    /// PDFs, images and other attachments, beside the notes (Kore #868).
    @ObservationIgnored private var fileEngine: CloudFileSyncEngine?
    /// Whether the Worker syncs attachments (`/info` says `files: true`), and
    /// when that was asked. Files sync only then, as on the Mac: an older
    /// Worker, or one without its R2 bucket, syncs notes alone, quietly.
    @ObservationIgnored private var filesOn: (on: Bool, asked: Date)?
    @ObservationIgnored private var live: LiveChannel?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var again = false
    @ObservationIgnored private var confirmNext = false
    /// Which engine's held deletion the user was shown: a yes confirms only that one.
    @ObservationIgnored private var shownPause: ShownPause?
    private enum ShownPause { case notes, files }
    @ObservationIgnored private var pushTimer: Task<Void, Never>?
    @ObservationIgnored private var pollTimer: Task<Void, Never>?
    @ObservationIgnored private var liveUp = false
    /// Failed runs in a row: sync backs off (3 s, 6 s… up to 5 min) so a
    /// Kore Cloud that is down isn't asked every few seconds.
    @ObservationIgnored private var failures = 0
    /// Until when a failed run holds back the runs nobody asked for (an edit's
    /// push, a live notice): only the poll and the user's own asks go sooner.
    @ObservationIgnored private var retryAt: ContinuousClock.Instant?
    /// True while this sync's own disk writes reach the store: not local edits.
    @ObservationIgnored private var applying = false

    private static let pushDelay: Duration = .milliseconds(300)
    private static let activePoll: Duration = .seconds(3)
    private static let idlePoll: Duration = .seconds(30)
    private static let maxBackoff: Duration = .seconds(300)

    /// The wait after `failures` failed runs in a row: doubling from the
    /// active poll, never past five minutes.
    private static func backoff(_ failures: Int) -> Duration {
        min(activePoll * (1 << min(failures, 7)), maxBackoff)
    }

    init(store: VaultStore) {
        self.store = store
        let paired = Self.pairedAccess(for: store.vaultID)
        access = paired?.access
        if access != nil, Self.isICloud(store.vaultID) || store.vaultID.hasPrefix(VaultEntry.Storage.picked.rawValue + ":") && PickedFolders.isICloud(store.vault.root) {
            status = .needsDeviceVault
        } else if paired?.adopted == true {
            // Joining now, as `connect` does: the starter notes stay here.
            store.vault.removeUntouchedStarterNotes()
        }
    }

    /// Kore Cloud and iCloud Drive never carry the same vault (Mario,
    /// 2026-12-13): with Kore Cloud on, the vault lives on this iPhone.
    /// On the Mac a vault's id is its folder's path: iCloud Drive's folders
    /// sit under ~/Library/Mobile Documents.
    static func isICloud(_ vaultID: String) -> Bool {
        vaultID.hasPrefix(VaultEntry.Storage.icloud.rawValue + ":") || vaultID.contains("/Library/Mobile Documents/")
    }

    /// True when this iPhone has a Kore Cloud, whichever vault it is paired with.
    static var isOn: Bool { CloudAccess.saved != nil }

    /// Kore Cloud is paired with one vault: another vault on this iPhone must
    /// not push its notes into the same space. A pairing made before vaults
    /// could be switched belongs to the first vault that opens.
    private static let pairedKey = "cloud.vault"

    private static func pairedAccess(for vaultID: String) -> (access: CloudAccess, adopted: Bool)? {
        guard !vaultID.isEmpty, let saved = CloudAccess.saved else { return nil }
        let paired = UserDefaults.standard.string(forKey: pairedKey)
        if paired == nil { pair(vaultID: vaultID) }
        return paired == nil || paired == vaultID ? (saved, paired == nil) : nil
    }

    /// Points Kore Cloud at another vault on this iPhone. That vault's first
    /// sync starts from nothing (its own CloudSyncState), so it only pulls.
    static func pair(vaultID: String) {
        UserDefaults.standard.set(vaultID, forKey: pairedKey)
    }

    /// Claims the device key in a pairing link from the Mac and keeps it.
    static func claim(link: String) async throws {
        guard let invite = CloudClient.parsePairingLink(link) else { throw CloudError.badLink }
        CloudAccess.saved = try await CloudClient.claim(url: invite.url, code: invite.code, name: deviceName)
    }

    var connected: Bool { access != nil }

    /// Kore Cloud's API with this device's key (Versions, Recently deleted).
    var client: CloudClient? { access.map { CloudClient(access: $0) } }

    /// Says why this app is about to write a note (a restore), before it
    /// writes it: the push that follows carries it, so Kore Cloud keeps the
    /// text it replaces.
    func noteReason(_ path: String, why: String) async {
        guard let access, status != .needsDeviceVault else { return }
        if engine == nil { engine = CloudSyncEngine(access: access, vault: store.vault) }
        await engine?.noteReason(path, why: why)
    }

    /// Starts syncing when this iPhone is connected (launch, back to foreground).
    func resume() {
        inBackground = false
        guard let access, status != .needsDeviceVault else { return }
        if engine == nil { engine = CloudSyncEngine(access: access, vault: store.vault) }
        if fileEngine == nil { fileEngine = CloudFileSyncEngine(access: access, vault: store.vault) }
        if live == nil {
            live = LiveChannel(access: access, onChange: { [weak self] in self?.syncSoon() },
                               onConnected: { [weak self] up in self?.liveUp = up })
        }
        syncSoon(force: true)
        schedulePoll()
    }

    /// The app went to the background: no sockets or timers while suspended.
    /// An edit not sent yet, or a sync under way, still finishes first: iOS
    /// gives the app a little time for it, so the note reaches Kore Cloud
    /// now rather than at the next launch.
    func suspend() {
        live?.close()
        live = nil
        liveUp = false
        pollTimer?.cancel()
        pushTimer?.cancel()
        inBackground = true
        if unsent || running != nil { finishInBackground() }
    }

    /// An edit since the last cycle started, not sent yet.
    @ObservationIgnored private var unsent = false
    @ObservationIgnored private var inBackground = false

    @ObservationIgnored private var flushing: Task<Void, Never>?
    /// The editor's last save reaching the store (its debounce plus margin, Kore's WATCHER_SETTLE_MS).
    private static let flushSettle: Duration = .milliseconds(600)
    /// Well inside the time iOS grants a backgrounded app.
    private static let flushLimit: Duration = .seconds(8)

    /// One last notes cycle with the time iOS grants a backgrounded app
    /// (Kore's `flushNow`): the last saves settle, then notes only, since an
    /// attachment upload can outlast that time. Cut off at `flushLimit`.
    private func finishInBackground() {
        guard engine != nil, flushing == nil else { return }
        #if os(iOS)
        var id = UIBackgroundTaskIdentifier.invalid
        let flush = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.flushSettle)
            guard !Task.isCancelled else { return }
            _ = await self?.refreshInBackground(deletions: true)
        }
        let timer = Task {
            try? await Task.sleep(for: Self.flushLimit)
            flush.cancel()
        }
        let end = { @MainActor in
            timer.cancel()
            if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid }
        }
        id = UIApplication.shared.beginBackgroundTask(withName: "kore.cloud.flush") {
            flush.cancel()
            Task { @MainActor in end() }
        }
        flushing = Task { @MainActor [weak self] in
            await flush.value
            self?.flushing = nil
            end()
        }
        #endif
    }

    /// A note changed on this iPhone: push it moments after the last keystroke.
    func localChanged() {
        guard connected, !applying else { return }
        unsent = true
        // Saved as the app left the screen: send it now, while iOS still lets it run.
        if inBackground { return finishInBackground() }
        pushTimer?.cancel()
        pushTimer = Task { [weak self] in
            try? await Task.sleep(for: Self.pushDelay)
            guard !Task.isCancelled else { return }
            self?.syncSoon()
        }
    }

    /// Sync now; a request during a sync folds into one more after it. After
    /// a failure only a forced run (the poll, the user's own ask) goes before
    /// the backoff is over.
    func syncSoon(force: Bool = false) {
        guard engine != nil else { return }
        if !force, let retryAt, ContinuousClock.now < retryAt { return }
        if running != nil {
            again = true
            return
        }
        running = Task { [weak self] in
            await self?.runOnce()
            guard let self else { return }
            self.running = nil
            if self.again {
                self.again = false
                self.syncSoon()
            }
        }
    }

    /// The devices and space of this Kore Cloud, for Settings, Sync.
    func devices() async throws -> CloudDevices {
        guard let access else { throw CloudError.http(401, "") }
        return try await CloudClient(access: access).devices()
    }

    /// The agents that connected, for Settings, Other AIs.
    /// The key an agent's sign-in takes from this device: its own device key,
    /// which Kore Cloud's sign-in page accepts from Worker 0.8.8. Nil on an
    /// older Worker, where the sign-in is approved from the Mac.
    func keyForAgents() async -> String? {
        guard let access, let version = await CloudClient(access: access).info()?.version else { return nil }
        let parts = version.split(separator: ".").compactMap { Int($0) }
        return parts.lexicographicallyPrecedes([0, 8, 8]) ? nil : access.key
    }

    func agents() async throws -> [CloudAgent] {
        guard let access else { throw CloudError.http(401, "") }
        return try await CloudClient(access: access).agents()
    }

    /// The address an agent adds as a custom connector (`connectorUrl`).
    var connectorURL: String? {
        access.map { $0.url.replacingOccurrences(of: "/+$", with: "", options: .regularExpression) + "/mcp" }
    }

    /// One notes cycle while iOS lets the app run in the background: the
    /// same engine and guards. A wake (BackgroundSync) deletes nothing on
    /// either side; the flush as the app leaves (`deletions`) sends the
    /// user's own last changes as the app would. It takes the place of a
    /// foreground cycle, so two never overlap, and cancelling it (iOS's time
    /// is up) stops it between pages. True when it finished.
    func refreshInBackground(deletions: Bool = false) async -> Bool {
        guard let access, status != .needsDeviceVault else { return false }
        if engine == nil { engine = CloudSyncEngine(access: access, vault: store.vault) }
        while let run = running { await run.value }
        guard let engine else { return false }
        let cycle = Task<Bool, Never> { [weak self] in
            do {
                _ = try await engine.sync(background: !deletions)
            } catch {
                print("[kore-native] background sync: \(error.localizedDescription)")
                return false
            }
            guard let self, self.engine === engine else { return false }
            self.notesInSync = await engine.trackedCount
            AgentInk.shared.record(await engine.takeAgentWrites())
            await self.show(engine.takeDiskChanges())
            if case .paused = self.status {} else { self.status = .synced(Date()) }
            return true
        }
        unsent = false
        let marker = Task<Void, Never> { _ = await cycle.value }
        running = marker
        let finished = await withTaskCancellationHandler { await cycle.value } onCancel: { cycle.cancel() }
        if running == marker { running = nil }
        if again {
            again = false
            syncSoon()
        }
        return finished
    }

    /// The user's yes to a paused mass deletion.
    func confirmDeletions() {
        confirmNext = true
        syncSoon(force: true)
    }

    private func runOnce() async {
        guard let engine else { return }
        unsent = false
        let confirm = confirmNext
        confirmNext = false
        if case .paused = status {} else { status = .syncing }
        let outcome: Status
        do {
            let paused = try await engine.sync(confirmDeletions: confirm && shownPause == .notes) { [weak self] step in
                Task { @MainActor in self?.step = step }
            }
            outcome = paused.map(Status.paused) ?? .synced(Date())
        } catch let error as CloudError {
            if case .unreachable = error { outcome = .offline(error.localizedDescription) } else { outcome = .failed(error.localizedDescription) }
        } catch {
            outcome = .failed(error.localizedDescription)
        }
        // Attachments sync even when the notes could not (Kore: "attachments
        // reconcile even when the note reconcile fails"); a held file
        // deletion shows when the notes have nothing held.
        var filesOutcome: Status?
        if let access, filesOn.map({ Date().timeIntervalSince($0.asked) > 600 }) ?? true,
           let info = await CloudClient(access: access).info() {
            filesOn = (info.files, Date())
        }
        if let fileEngine, filesOn?.on == true {
            do {
                if let held = try await fileEngine.sync(confirmDeletions: confirm && shownPause == .files) { filesOutcome = .paused(held) }
            } catch {
                print("[kore-native] file sync: \(error.localizedDescription)")
            }
        }
        // Disconnected meanwhile: this run's answer no longer applies.
        guard self.engine === engine else { return }
        if case .failed = outcome { failures += 1 } else { failures = 0 }
        retryAt = failures == 0 ? nil : ContinuousClock.now + Self.backoff(failures)
        step = nil
        if case .synced = outcome, let filesOutcome { status = filesOutcome } else { status = outcome }
        if case .paused = outcome { shownPause = .notes } else if case .paused = status { shownPause = .files } else { shownPause = nil }
        notesInSync = await engine.trackedCount
        AgentInk.shared.record(await engine.takeAgentWrites())
        await show(engine.takeDiskChanges())
        if let touched = await fileEngine?.takeTouched(), !touched.isEmpty {
            NotificationCenter.default.post(name: .koreFilesChangedOnDisk, object: touched)
        }
    }

    /// Tells the lists and an open editor what sync wrote. A big batch (the
    /// first sync) reloads the list once instead of row by row.
    private func show(_ disk: (changed: [String], removed: [String])) async {
        applying = true
        defer { applying = false }
        if disk.changed.count + disk.removed.count > 50 {
            await store.load()
            return
        }
        for path in disk.removed { store.noteRemovedOnDisk(path) }
        // The app updates the list from this, and an open editor showing the
        // note reloads it (when nothing typed there waits to be saved).
        for path in disk.changed { NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path) }
    }

    private func schedulePoll() {
        pollTimer?.cancel()
        pollTimer = Task { [weak self] in
            while !Task.isCancelled {
                let base = (self?.liveUp ?? true) ? Self.idlePoll : Self.activePoll
                let failures = self?.failures ?? 0
                let delay = failures == 0 ? base : max(base, Self.backoff(failures))
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                self?.syncSoon(force: true)
            }
        }
    }

    // MARK: Pairing

    /// Joins the Kore Cloud in a pairing link from the Mac, then syncs this
    /// vault. An iCloud vault never gets here: VaultSession pairs a new vault
    /// on this iPhone instead.
    func connect(link: String) async throws {
        try await Self.claim(link: link)
        guard let access = CloudAccess.saved else { throw CloudError.badLink }
        Self.pair(vaultID: store.vaultID)
        // The list must drop them too, or it keeps showing notes that are gone.
        for path in store.vault.removeUntouchedStarterNotes() { store.noteRemovedOnDisk(path) }
        self.access = access
        status = .syncing
        resume()
    }

    /// Stops syncing and forgets the key. The notes stay on this device.
    /// Kore Cloud is asked to take the device off its list too (a Worker
    /// before 0.8.8 refuses, and the Mac can remove it): best effort, after
    /// everything here is already forgotten. The task answers its status.
    @discardableResult
    func disconnect() -> Task<Int?, Never>? {
        let leaving = access.map { CloudClient(access: $0) }
        suspend()
        running?.cancel()
        running = nil
        engine = nil
        fileEngine = nil
        filesOn = nil
        CloudAccess.saved = nil
        UserDefaults.standard.removeObject(forKey: Self.pairedKey)
        CloudSyncState.eraseAll()
        access = nil
        status = .off
        notesInSync = 0
        guard let leaving else { return nil }
        return Task { await leaving.revokeSelf() }
    }
}

/// Kore Cloud's live channel (live-channel.ts): a WebSocket that hears
/// `{"seq": n}` the moment any writer changes the vault. It reconnects with
/// a growing delay and keeps itself alive with a ping.
@MainActor
final class LiveChannel: NSObject, URLSessionWebSocketDelegate {
    private let url: URL
    /// "kore-live" first, then the device key: the Worker reads it there.
    private let protocols: [String]
    private let onChange: @MainActor () -> Void
    private let onConnected: @MainActor (Bool) -> Void
    private var session: URLSession?
    private var socket: URLSessionWebSocketTask?
    private var ping: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var retryDelay: Duration = .seconds(1)
    private var closed = false

    init(access: CloudAccess, onChange: @escaping @MainActor () -> Void, onConnected: @escaping @MainActor (Bool) -> Void) {
        let ws = access.url.replacingOccurrences(of: "^http", with: "ws", options: .regularExpression) + "/sync/live"
        url = URL(string: ws)!
        protocols = ["kore-live", access.key]
        self.onChange = onChange
        self.onConnected = onConnected
        super.init()
        open()
    }

    func close() {
        closed = true
        ping?.cancel()
        retry?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        session?.invalidateAndCancel()
    }

    private func open() {
        guard !closed else { return }
        session?.invalidateAndCancel()
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
        self.session = session
        let socket = session.webSocketTask(with: url, protocols: protocols)
        self.socket = socket
        socket.resume()
        listen(socket)
    }

    private func listen(_ socket: URLSessionWebSocketTask) {
        socket.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.socket === socket else { return }
                switch result {
                case .success(let message):
                    if case .string(let text) = message, text == "pong" {} else { self.onChange() }
                    self.listen(socket)
                case .failure:
                    self.dropped()
                }
            }
        }
    }

    private func dropped() {
        ping?.cancel()
        onConnected(false)
        guard !closed else { return }
        let delay = retryDelay
        retryDelay = min(retryDelay * 2, .seconds(30))
        retry = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.open()
        }
    }

    nonisolated func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        Task { @MainActor in
            guard self.socket === webSocketTask else { return }
            self.retryDelay = .seconds(1)
            self.onConnected(true)
            self.onChange() // it may have missed some while it was down
            self.ping?.cancel()
            self.ping = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(30))
                    guard !Task.isCancelled else { return }
                    self?.socket?.send(.string("ping")) { _ in }
                }
            }
        }
    }
}

extension KoreCloudSync {
    /// The name this device shows in Kore Cloud's device list.
    static var deviceName: String {
        #if canImport(UIKit)
        UIDevice.current.name
        #else
        Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        #endif
    }
}
