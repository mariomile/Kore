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
    /// Notes and attachments Kore Cloud refused, by path, with its reason:
    /// still here, waiting, and sent again by every full sync.
    var notUploaded: [String: String] { notesRefused.merging(filesRefused) { note, _ in note } }
    private var notesRefused: [String: String] = [:]
    private var filesRefused: [String: String] = [:]
    /// What the running cycle is on, while one runs.
    private(set) var step: SyncProgress?
    /// Kore Cloud no longer takes this device's key: it was removed there.
    private(set) var refused = false
    /// The apps Kore Cloud let in, as last read (`watchAgents`).
    private(set) var agents: [CloudAgent] = []

    @ObservationIgnored let store: VaultStore
    @ObservationIgnored private var engine: CloudSyncEngine?
    /// PDFs, images and other attachments, beside the notes (Kore #868).
    @ObservationIgnored private var fileEngine: CloudFileSyncEngine?
    /// Whether the Worker syncs attachments (`/info` says `files: true`), and
    /// when that was asked. Files sync only then, as on the Mac: an older
    /// Worker, or one without its R2 bucket, syncs notes alone, quietly.
    @ObservationIgnored private var filesOn: (on: Bool, asked: Date)?
    @ObservationIgnored private var live: LiveChannel?
    @ObservationIgnored private var running: Task<Void, Never>?
    /// What a run does, as vault-sync.ts splits it: an edit only sends what
    /// changed, a notice or a poll only pulls (and sends what waits), and a
    /// full cycle also compares every file on disk.
    enum Cycle: Int { case pull, full }
    private struct Work {
        var flush = false
        var cycle: Cycle?
        /// The user (or coming back to the app) asked: the status says it runs.
        var shown = false
        var isEmpty: Bool { !flush && cycle == nil }
    }
    /// Asked for while a run was under way: folded into one more after it.
    @ObservationIgnored private var queued = Work()
    /// Attachments run on their own, so a large upload never holds a note back.
    @ObservationIgnored private var runningFiles: Task<Void, Never>?
    @ObservationIgnored private var queuedFiles = Work()
    /// A file deletion held for the user's yes; it shows once the notes have nothing held.
    @ObservationIgnored private var filesHeld: CloudSyncEngine.Paused?
    /// Why the last file run failed; it shows once the notes are in sync
    /// (Kore's combinedStatus: either one out is out).
    @ObservationIgnored private var filesProblem: Status?
    /// Counts of each kind of run, for the tests.
    @ObservationIgnored private(set) var runs = (flushes: 0, pulls: 0, fulls: 0)
    /// When a full cycle last compared the whole disk.
    @ObservationIgnored private var comparedAt: ContinuousClock.Instant?
    @ObservationIgnored private var attachmentWatch: NSObjectProtocol?
    /// The last of the exchanges of the types' order and the pins (`syncOrganization`).
    @ObservationIgnored var organizing: Task<Void, Never>?
    /// The question the user said yes to, until a sync takes the answer.
    /// The user's yes: which engine's pause, and the paths it listed then.
    @ObservationIgnored private var confirmed: (pause: ShownPause, paths: Set<String>)?
    /// Which engine's held deletion the user was shown: a yes confirms only that one.
    @ObservationIgnored private var shownPause: ShownPause?
    private enum ShownPause { case notes, files }
    @ObservationIgnored private var pushTimer: Task<Void, Never>?
    @ObservationIgnored private var pollTimer: Task<Void, Never>?
    @ObservationIgnored private var liveUp = false
    /// Failed runs in a row: sync backs off (3 s, 6 s… up to 5 min) so a
    /// Kore Cloud that is down isn't asked every few seconds.
    @ObservationIgnored private var failures = 0
    /// Until when a failed run holds back the pulls nobody asked for (a live
    /// notice): the poll, the user's own asks and any edit go sooner.
    @ObservationIgnored private var retryAt: ContinuousClock.Instant?
    /// True while this sync's own disk writes reach the store: not local edits.
    @ObservationIgnored private(set) var applying = false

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
        if access != nil, keptByICloud {
            status = .needsDeviceVault
        } else if paired?.adopted == true {
            // Joining now, as `connect` does: the starter notes stay here.
            store.vault.removeUntouchedStarterNotes()
        }
    }

    /// Reads this vault's key again when it had none. iOS also starts Kore
    /// with the iPhone locked, when the Keychain can refuse: that is "not
    /// now", never "sync is off" for as long as the app lives.
    private func recoverAccess() {
        guard access == nil, Self.pairedVaultID == store.vaultID, let saved = CloudAccess.saved else { return }
        access = saved
        if keptByICloud { status = .needsDeviceVault }
    }

    private var keptByICloud: Bool {
        Self.isICloud(store.vaultID) || store.vaultID.hasPrefix(VaultEntry.Storage.picked.rawValue + ":") && PickedFolders.isICloud(store.vault.root)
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
    /// could be switched belongs to the first vault that opens, except in a
    /// test build: that one syncs only a vault paired in it by hand.
    private static let pairedKey = AppBuild.current.own("cloud.vault")

    private static func pairedAccess(for vaultID: String) -> (access: CloudAccess, adopted: Bool)? {
        guard !vaultID.isEmpty, let saved = CloudAccess.saved else { return nil }
        if let paired = pairedVaultID { return paired == vaultID ? (saved, false) : nil }
        // A test build can find a key another one was paired with: the names are
        // apart from the installed Kore's, not from each other's.
        guard AppBuild.current.isReleased else { return nil }
        pair(vaultID: vaultID)
        return (saved, true)
    }

    /// The vault Kore Cloud syncs on this device.
    static var pairedVaultID: String? { UserDefaults.standard.string(forKey: pairedKey) }

    /// Points Kore Cloud at another vault on this iPhone. That vault's first
    /// sync starts from nothing (its own CloudSyncState), so it only pulls.
    static func pair(vaultID: String) {
        UserDefaults.standard.set(vaultID, forKey: pairedKey)
    }

    /// What a pairing link for the Kore Cloud at `url` means here.
    enum Invite {
        /// No Kore Cloud on this device yet: just connect.
        case first
        /// The one this vault syncs with already: nothing to do.
        case known
        /// The same one, after it removed this device.
        case again
        /// Kore Cloud syncs another vault here, or can't sync this one.
        case moves
        /// Another Kore Cloud takes over.
        case replaces
    }

    func invite(to url: String) -> Invite {
        guard let saved = CloudAccess.saved else { return .first }
        guard access != nil, status != .needsDeviceVault else { return .moves }
        guard saved.url == url else { return .replaces }
        return refused ? .again : .known
    }

    /// Claims the device key in a pairing link from the Mac and keeps it. The
    /// key it takes the place of leaves its Kore Cloud's list, best effort.
    static func claim(link: String) async throws {
        guard let invite = CloudClient.parsePairingLink(link) else { throw CloudError.badLink }
        let access = try await CloudClient.claim(url: invite.url, code: invite.code, name: deviceName)
        let old = CloudAccess.saved
        CloudAccess.saved = access
        if let old, (old.url, old.deviceId) != (access.url, access.deviceId) {
            Task { await CloudClient(access: old).revokeSelf() }
        }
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

    /// The last text of a note this iPhone and Kore Cloud share, with its
    /// version, from the sync that is running.
    func agreed(on path: String) async -> (version: Int, source: String)? {
        guard let access, status != .needsDeviceVault else { return nil }
        if engine == nil { engine = CloudSyncEngine(access: access, vault: store.vault) }
        return await engine?.agreed(on: path)
    }

    /// Starts syncing when this iPhone is connected (launch, back to foreground).
    func resume() {
        inBackground = false
        recoverAccess()
        guard let access, status != .needsDeviceVault else { return }
        if engine == nil { engine = CloudSyncEngine(access: access, vault: store.vault) }
        if fileEngine == nil { fileEngine = CloudFileSyncEngine(access: access, vault: store.vault) }
        if live == nil {
            live = LiveChannel(access: access, onChange: { [weak self] in self?.syncSoon() },
                               onOrganized: { [weak self] in self?.syncOrganization() },
                               onConnected: { [weak self] up in self?.liveUp = up })
        }
        if attachmentWatch == nil {
            // What Tauri's watcher does: every write of this app, whoever made it.
            let root = store.vault.root
            attachmentWatch = Vault.onWrote(under: root) { [weak self] path in
                // A folder: everything in it moved.
                var isFolder: ObjCBool = false
                let all = FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path, isDirectory: &isFolder) && isFolder.boolValue
                self?.localChanged(all ? nil : [path])
                if path == ConnectorSettingsStore.vaultFile { self?.syncOrganization(edited: true) }
            }
        }
        // The look at every file a foreground owes runs quietly, as Tauri's
        // pill never turns for a routine pass: only a long one or a problem shows.
        if let retryAt, ContinuousClock.now < retryAt {} else { run(Work(cycle: .full, shown: false)) }
        schedulePoll()
        syncOrganization()
        sendPushToken()
        #if os(iOS)
        sendActivityTokens()
        Task.detached(priority: .utility) { _ = CloudAccess.allowedWhileLocked }
        Task { await adoptLayout(access) }
        #endif
    }

    /// The Mac's folders and note names, read again each time the app comes
    /// up. New ones change how every note reads: the index and the lists
    /// start from them. Never sent from here.
    func adoptLayout(_ access: CloudAccess) async {
        let root = store.vault.root
        do {
            let layout = try await CloudClient(access: access).layout()
            // Disconnected, or paired to another Kore Cloud, meanwhile.
            guard self.access?.key == access.key, try layout?.save(root: root) ?? CloudLayout.forget(root: root) else { return }
            Vault.wrote(CloudLayout.file(root))
            store.reloadDaily()
            await store.load()
        } catch {
            print("[kore-native] vault layout: \(error.localizedDescription)")
        }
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

    /// Notes or files changed on this iPhone: `paths` go up moments after the
    /// last keystroke, with no pull and no look at the rest of the vault. Nil
    /// when the change can't be named: the whole vault is compared then.
    func localChanged(_ paths: [String]?) {
        guard connected, !applying else { return }
        unsent = true
        if let paths { edited.formUnion(paths) } else { editedAll = true }
        // Saved as the app left the screen: send it now, while iOS still lets it run.
        if inBackground { return finishInBackground() }
        pushTimer?.cancel()
        pushTimer = Task { [weak self] in
            try? await Task.sleep(for: Self.pushDelay)
            guard !Task.isCancelled, let self else { return }
            // An edit always goes, whatever failed before it (vault-sync.ts):
            // only polls and notices back off.
            self.run(self.editedAll ? Work(cycle: .full) : Work(flush: true))
        }
    }

    /// Paths edited since they were last handed to the engines.
    @ObservationIgnored private var edited = Set<String>()
    @ObservationIgnored private var editedAll = false

    /// Tells both engines what was edited, before they run.
    private func handOverEdits() async {
        let paths = Array(edited)
        edited = []
        guard !paths.isEmpty else { return }
        await engine?.localChanged(paths)
        await fileEngine?.localChanged(paths)
    }

    /// Sync now: a full cycle when forced (a resume, the user's own ask), a
    /// pull for a live notice. After a failure a notice waits for the backoff.
    func syncSoon(force: Bool = false) {
        if !force, let retryAt, ContinuousClock.now < retryAt { return }
        run(Work(cycle: force ? .full : .pull, shown: force))
    }

    /// One run at a time; what is asked during it folds into one more after it.
    private func run(_ work: Work) {
        guard engine != nil else { return }
        guard running == nil else {
            queued = Self.merged(queued, work)
            return
        }
        running = Task { [weak self] in
            await self?.runOnce(work)
            // Cancelled by a disconnect: what runs now is not this one's to end.
            guard let self, !Task.isCancelled else { return }
            self.running = nil
            self.runQueued()
        }
    }

    private func runQueued() {
        let next = queued
        queued = Work()
        if !next.isEmpty { run(next) }
    }

    private static func merged(_ a: Work, _ b: Work) -> Work {
        Work(flush: a.flush || b.flush, cycle: [a.cycle, b.cycle].compactMap { $0 }.max { $0.rawValue < $1.rawValue }, shown: a.shown || b.shown)
    }

    /// The devices and space of this Kore Cloud, for Settings, Sync.
    func devices() async throws -> CloudDevices {
        guard let access else { throw CloudError.http(401, "") }
        return try await CloudClient(access: access).devices()
    }

    /// The key an agent's sign-in takes from this device: its own device key,
    /// which Kore Cloud's sign-in page accepts from Worker 0.8.8. Nil on an
    /// older Worker, where the sign-in is approved from the Mac.
    func keyForAgents() async -> String? {
        guard let access, let version = await CloudClient(access: access).info()?.version else { return nil }
        let parts = version.split(separator: ".").compactMap { Int($0) }
        return parts.lexicographicallyPrecedes([0, 8, 8]) ? nil : access.key
    }

    /// Reads `agents` for a page that shows them, and for a minute more: an
    /// app that has just been let in finishes in its own browser, and nothing
    /// here hears of it. No longer than that: each read is one of the 1,000
    /// lists a day of Cloudflare's free plan. The page starts it again when
    /// the person comes back to Kore.
    func watchAgents() async {
        for wait in [0, 2, 3, 3, 5, 5, 10, 15, 20] {
            guard (try? await Task.sleep(for: .seconds(wait))) != nil else { return }
            await refreshAgents()
        }
    }

    private func refreshAgents() async {
        guard let client else { agents = []; return }
        guard let now = try? await client.agents(), now != agents else { return }
        agents = now
    }

    /// Shows an app out of Kore Cloud, every time it signed in: it has to ask again.
    func disconnect(_ agent: ConnectedAgent) async throws {
        guard let client else { throw CloudError.http(401, "") }
        // Asked again first: it may have signed in once more since the page read them.
        let grants = ConnectedAgent.rows(try await client.agents()).first { $0.id == agent.id }?.grants ?? []
        try await disconnect(grants, from: client)
    }

    /// Shows every app out, also one that came in since the page read them.
    func disconnectAll() async throws {
        guard let client else { throw CloudError.http(401, "") }
        try await disconnect(try await client.agents(), from: client)
    }

    /// One that fails doesn't keep the others in.
    private func disconnect(_ grants: [CloudAgent], from client: CloudClient) async throws {
        var failure: Error?
        for grant in grants {
            do { try await client.disconnect(grant) } catch { failure = error }
        }
        await refreshAgents()
        if let failure { throw failure }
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
        recoverAccess()
        guard let access, status != .needsDeviceVault else { return false }
        if engine == nil { engine = CloudSyncEngine(access: access, vault: store.vault) }
        while let run = running { await run.value }
        guard let engine else { return false }
        // A change that couldn't be named needs the look at every file.
        let all = editedAll
        editedAll = false
        let cycle = Task<Bool, Never> { [weak self] in
            do {
                // Leaving the app sends what was edited, like any edit; a wake
                // pulls too. Either way within the time iOS gives.
                await self?.handOverEdits()
                if deletions, !all {
                    _ = try await engine.flush()
                } else {
                    let paused = try await engine.sync(background: !deletions)
                    // A wake sends no deletion: the app looks again.
                    if all, !deletions || Self.stoppedShort(paused) { self?.editedAll = true }
                }
            } catch {
                self?.unsent = true
                if all { self?.editedAll = true }
                print("[kore-native] background sync: \(error.localizedDescription)")
                return false
            }
            guard let self, self.engine === engine else { return false }
            self.notesInSync = await engine.trackedCount
            await took(engine.takeAgentWrites())
            await self.show(engine.takeDiskChanges())
            if case .paused = self.status {} else { self.status = .synced(Date()) }
            return true
        }
        unsent = false
        let marker = Task<Void, Never> { _ = await cycle.value }
        running = marker
        let finished = await withTaskCancellationHandler { await cycle.value } onCancel: { cycle.cancel() }
        // iOS may put the app away right after this.
        await AgentInkFile.settled()
        if running == marker { running = nil }
        runQueued()
        return finished
    }

    // MARK: Silent push

    /// The APNs token iOS gave this app. It belongs to the device, not to a
    /// vault: whichever session is paired sends it.
    static var pushToken: Data?
    /// What Kore Cloud took since launch, and from which device key: the
    /// token goes once per launch (Apple's advice), and again after a re-pair.
    private static var pushSent: (deviceId: String, registration: PushRegistration)?

    /// Gives Kore Cloud this device's APNs token: Kore Cloud then wakes the
    /// app right after another device writes. A Worker without silent push
    /// leaves the app on BGAppRefresh.
    func sendPushToken() {
        guard let access, status != .needsDeviceVault, let token = Self.pushToken,
              let topic = Bundle.main.bundleIdentifier else { return }
        let registration = PushRegistration(deviceToken: token, env: PushRegistration.buildEnvironment, topic: topic)
        if let sent = Self.pushSent, sent.deviceId == access.deviceId, sent.registration == registration { return }
        Task {
            do {
                switch try await CloudClient(access: access).registerPush(registration) {
                case .accepted:
                    Self.pushSent = (access.deviceId, registration)
                    print("[kore-native] push token given to Kore Cloud (\(registration.env.rawValue))")
                case .unsupported: print("[kore-native] Kore Cloud sends no silent push yet: background sync stays on iOS's own wakes")
                }
            } catch {
                print("[kore-native] push token not sent: \(error.localizedDescription)")
            }
        }
    }

    #if os(iOS)
    /// The Live Activity tokens Kore Cloud took since launch, and from which device key.
    private static var activitySent: [ActivityTarget.Kind: (deviceId: String, target: ActivityTarget)] = [:]
    /// The device key whose Kore Cloud knows no such call: a wake leaves it alone, and opening the app asks again, as it may be a newer one by then.
    private static var activityRefused: String?

    /// Gives Kore Cloud the tokens that show an agent at work with the app closed.
    func sendActivityTokens() {
        guard let access, status != .needsDeviceVault, let topic = Bundle.main.bundleIdentifier else { return }
        for kind in ActivityTarget.Kind.allCases {
            guard let token = AgentIsland.tokens[kind] else { continue }
            let target = ActivityTarget(kind: kind, token: token, env: PushRegistration.buildEnvironment, topic: topic)
            if let sent = Self.activitySent[kind], sent.deviceId == access.deviceId, sent.target == target { continue }
            Task {
                do {
                    let accepted = try await CloudClient(access: access).registerActivity(target) == .accepted
                    Self.activityRefused = accepted ? nil : access.deviceId
                    if accepted { Self.activitySent[kind] = (access.deviceId, target) }
                } catch {
                    print("[kore-native] Live Activity token not sent: \(error.localizedDescription)")
                }
            }
        }
    }
    #endif

    /// What a silent push came to.
    enum WakeResult: Equatable { case nothingNew, synced, failed }

    /// A silent push while the app is in the background: one pull and flush,
    /// as a BGAppRefresh wake (same engine, same guards, no deletions),
    /// unless this device already has what the push announces.
    func wake(_ push: PushWake) async -> WakeResult {
        recoverAccess()
        guard let access, status != .needsDeviceVault else { return .failed }
        #if os(iOS)
        // One iOS gave while the key could not be read, or whose sending failed.
        if Self.activityRefused != access.deviceId { sendActivityTokens() }
        #endif
        if engine == nil { engine = CloudSyncEngine(access: access, vault: store.vault) }
        if let engine, !push.isNews(after: await engine.cursor), !unsent, edited.isEmpty, !editedAll { return .nothingNew }
        return await refreshInBackground() ? .synced : .failed
    }

    /// The user's yes to a paused mass deletion.
    func confirmDeletions() {
        guard let shownPause, case .paused(let held) = status else { return }
        switch held {
        case .incoming(_, _, let paths), .outgoing(_, _, let paths): confirmed = (shownPause, Set(paths))
        }
        syncSoon(force: true)
    }

    private func runOnce(_ work: Work) async {
        guard let engine else { return }
        unsent = false
        // A change that couldn't be named needs the look at every file,
        // whatever this run was for; until one is done, it is still owed.
        let all = editedAll
        editedAll = false
        var work = work
        if all { work.cycle = .full }
        await handOverEdits()
        // An edit going up, or a quiet check, changes nothing worth telling:
        // the pill stays on Synced instead of flipping after every pause.
        let quiet = if case .synced = status { !work.shown } else { !work.shown && shownPause == .files }
        if case .paused = status {} else if !quiet { status = .syncing }
        // A quiet pass that runs long (a day of changes from the Mac) says so after a second.
        let slow: Task<Void, Never>? = quiet && work.cycle != nil ? Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(1))) != nil, let self, case .synced = self.status else { return }
            self.status = .syncing
        } : nil
        defer { slow?.cancel() }
        var outcome: Status
        var refused = false
        do {
            var paused: CloudSyncEngine.Paused?
            if let cycle = work.cycle {
                if cycle == .full { runs.fulls += 1 } else { runs.pulls += 1 }
                // Notes edited here go up even when the pull fails.
                if work.flush { _ = try? await engine.flush() }
                let yes = confirmed?.pause == .notes ? confirmed?.paths : nil
                if yes != nil { confirmed = nil }
                paused = try await engine.sync(confirmDeletions: yes != nil, shown: yes, scan: cycle == .full) { [weak self] step in
                    let progress = SyncProgress(step: step)
                    Task { @MainActor in
                        guard let self, self.engine === engine else { return }
                        self.step = progress
                    }
                }
                if cycle == .full {
                    if Self.stoppedShort(paused) { editedAll = editedAll || all } else { comparedAt = .now }
                }
            } else {
                runs.flushes += 1
                paused = try await engine.flush()
            }
            outcome = paused.map(Status.paused) ?? .synced(Date())
        } catch let error as CloudError {
            if case .http(401, _, _) = error { refused = true }
            if case .unreachable = error { outcome = .offline(error.localizedDescription) } else { outcome = .failed(error.localizedDescription) }
        } catch {
            outcome = .failed(error.localizedDescription)
        }
        // Disconnected meanwhile: this run's answer no longer applies.
        guard self.engine === engine else { return }
        switch outcome {
        case .offline, .failed:
            unsent = true
            if all { editedAll = true }
        default: self.refused = false
        }
        // Attachments sync even when the notes could not (Kore: "attachments
        // reconcile even when the note reconcile fails").
        runFiles(work)
        if case .failed = outcome {
            // A failed edit is sent again by the next poll: it doesn't push
            // that poll further away.
            if work.cycle != nil {
                failures += 1
                retryAt = ContinuousClock.now + Self.backoff(failures)
            }
        } else {
            failures = 0
            retryAt = nil
        }
        if refused { self.refused = true }
        step = nil
        settle(outcome)
        notesInSync = await engine.trackedCount
        notesRefused = await engine.refused
        await took(engine.takeAgentWrites())
        await show(engine.takeDiskChanges())
    }

    private func took(_ writes: [AgentWrite]) async {
        AgentInk.shared.record(writes)
        #if os(iOS)
        await AgentIsland.show(writes, root: store.vault.root)
        #endif
    }

    /// Whether a cycle ended before it looked at this iPhone's files: it
    /// does while an incoming wipe waits for the user.
    private static func stoppedShort(_ paused: CloudSyncEngine.Paused?) -> Bool {
        if case .incoming = paused { true } else { false }
    }

    /// The notes' answer, or what the files have to say behind it.
    private func settle(_ outcome: Status) {
        if case .paused = outcome {
            (status, shownPause) = (outcome, .notes)
        } else if case .synced = outcome, let filesHeld {
            (status, shownPause) = (.paused(filesHeld), .files)
        } else if case .synced = outcome, let filesProblem {
            (status, shownPause) = (filesProblem, .files)
        } else {
            (status, shownPause) = (outcome, nil)
        }
    }

    /// Attachments, beside the notes and never in their way.
    private func runFiles(_ work: Work) {
        guard runningFiles == nil else {
            queuedFiles = Self.merged(queuedFiles, work)
            return
        }
        runningFiles = Task { [weak self] in
            await self?.runFilesOnce(work)
            guard let self, !Task.isCancelled else { return }
            self.runningFiles = nil
            let next = self.queuedFiles
            self.queuedFiles = Work()
            if !next.isEmpty { self.runFiles(next) }
        }
    }

    private func runFilesOnce(_ work: Work) async {
        guard let access, let files = fileEngine else { return }
        // A typed line has no file to send: not even a question to the Worker.
        if work.cycle == nil, await !files.hasPending { return }
        if filesOn.map({ Date().timeIntervalSince($0.asked) > 600 }) ?? true, let info = await CloudClient(access: access).info() {
            filesOn = (info.files, Date())
        }
        guard filesOn?.on == true else {
            (filesHeld, filesProblem) = (nil, nil)
            return settleFiles()
        }
        do {
            let held: CloudSyncEngine.Paused?
            if let cycle = work.cycle {
                let yes = confirmed?.pause == .files ? confirmed?.paths : nil
                if yes != nil { confirmed = nil }
                held = try await files.sync(confirmDeletions: yes != nil, shown: yes, scan: cycle == .full)
            } else {
                held = try await files.flush()
            }
            guard fileEngine === files else { return }
            (filesHeld, filesProblem) = (held, nil)
        } catch {
            guard fileEngine === files else { return }
            print("[kore-native] file sync: \(error.localizedDescription)")
            filesProblem = if case .unreachable? = error as? CloudError { .offline(error.localizedDescription) } else { .failed(error.localizedDescription) }
        }
        settleFiles()
        guard fileEngine === files else { return }
        filesRefused = await files.refused
        let touched = await files.takeTouched()
        store.vault.index?.wrote(touched)
        Vault.filesChanged(touched)
        store.onTakenAway?(touched.map { Departure(path: $0) })
    }

    /// Shows the files' news when the notes are in sync or the status is
    /// already the files' own; the notes' own news stays.
    private func settleFiles() {
        if case .synced(let at) = status { settle(.synced(at)) } else if shownPause == .files { settle(.synced(Date())) }
    }

    /// Tells the lists and an open editor what sync wrote, and only that:
    /// it is read off the main thread and changes the list once.
    private func show(_ disk: (changed: [String], removed: [Departure])) async {
        guard !disk.changed.isEmpty || !disk.removed.isEmpty else { return }
        let removed = disk.removed.map(\.path)
        let batch = disk.changed.count + disk.removed.count > 50
        // Before `applying`: what the person saves while this reads is theirs to send.
        await store.notesChangedOnDisk(disk.changed, removed: removed)
        applying = true
        defer { applying = false }
        if !batch { store.onLocalChange?(disk.changed + removed) }
        // An open editor showing the note reloads it (when nothing typed
        // there waits to be saved).
        for path in disk.changed {
            NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path, userInfo: ["listed": true])
        }
        store.onTakenAway?(disk.removed)
    }

    private func schedulePoll() {
        pollTimer?.cancel()
        pollTimer = Task { [weak self] in
            while !Task.isCancelled {
                let base = (self?.liveUp ?? true) ? Self.idlePoll : Self.activePoll
                let failures = self?.failures ?? 0
                let wait = failures == 0 ? base : max(base, Self.backoff(failures))
                // Coming back during a backoff keeps its retry time instead of starting it again.
                let delay = self?.retryAt.map { max(.zero, min(wait, $0 - ContinuousClock.now)) } ?? wait
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self else { return }
                // Every file is compared twice a minute at most: the net under
                // a write this app made without saying which note it was.
                let due = self.comparedAt.map { ContinuousClock.now - $0 >= Self.idlePoll } ?? true
                self.run(Work(cycle: due ? .full : .pull))
            }
        }
    }

    // MARK: Pairing

    /// Joins the Kore Cloud in a pairing link from the Mac, then syncs this
    /// vault. An iCloud vault never gets here: VaultSession pairs a new vault
    /// on this iPhone instead.
    func connect(link: String) async throws {
        let had = Self.isOn
        try await Self.claim(link: link)
        guard let access = CloudAccess.saved else { throw CloudError.badLink }
        // It takes over from another Kore Cloud or another vault: the old
        // engine and sync state go before the new one starts.
        if had { stop() }
        // So does the layout another Kore Cloud gave: resume reads this one's.
        if (try? CloudLayout.forget(root: store.vault.root)) == true { Vault.wrote(CloudLayout.file(store.vault.root)) }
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
        stop()
        CloudAccess.saved = nil
        UserDefaults.standard.removeObject(forKey: Self.pairedKey)
        guard let leaving else { return nil }
        Self.pushSent = nil
        #if os(iOS)
        Self.activitySent = [:]
        AgentIsland.clear()
        #endif
        return Task {
            // Before the revoke, which ends the key this call needs.
            await leaving.unregisterPush()
            await leaving.unregisterActivity()
            return await leaving.revokeSelf()
        }
    }

    /// Ends every run and forgets what was synced, so nothing of it (a retry
    /// time, a question, an edit to send) reaches what connects next.
    private func stop() {
        running?.cancel()
        running = nil
        (unsent, edited, editedAll) = (false, [], false)
        suspend()
        runningFiles?.cancel()
        runningFiles = nil
        organizing?.cancel()
        organizing = nil
        (queued, queuedFiles, filesHeld, filesProblem) = (Work(), Work(), nil, nil)
        (confirmed, shownPause, comparedAt) = (nil, nil, nil)
        (failures, retryAt, refused, step) = (0, nil, false, nil)
        (notesRefused, filesRefused) = ([:], [:])
        if let attachmentWatch { NotificationCenter.default.removeObserver(attachmentWatch) }
        attachmentWatch = nil
        engine = nil
        fileEngine = nil
        filesOn = nil
        CloudSyncState.eraseAll()
        access = nil
        status = .off
        notesInSync = 0
    }
}

/// Kore Cloud's live channel (live-channel.ts): a WebSocket that hears
/// `{"seq": n}` the moment any writer changes the vault, and
/// `{"organization": n}` when the types' order or the pins change. It
/// reconnects with a growing delay and keeps itself alive with a ping.
@MainActor
final class LiveChannel: NSObject, URLSessionWebSocketDelegate {
    private let url: URL
    /// "kore-live" first, then the device key: the Worker reads it there.
    private let protocols: [String]
    private let onChange: @MainActor () -> Void
    private let onOrganized: @MainActor () -> Void
    private let onConnected: @MainActor (Bool) -> Void
    private var session: URLSession?
    private var socket: URLSessionWebSocketTask?
    private var ping: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var retryDelay: Duration = .seconds(1)
    private var closed = false

    init(access: CloudAccess, onChange: @escaping @MainActor () -> Void, onOrganized: @escaping @MainActor () -> Void, onConnected: @escaping @MainActor (Bool) -> Void) {
        let ws = access.url.replacingOccurrences(of: "^http", with: "ws", options: .regularExpression) + "/sync/live"
        url = URL(string: ws)!
        protocols = ["kore-live", access.key]
        self.onChange = onChange
        self.onOrganized = onOrganized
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
                    switch message {
                    case .string("pong"): break
                    case .string(let text) where text.hasPrefix("{\"organization\""): self.onOrganized()
                    default: self.onChange()
                    }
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
            // It may have missed some while it was down.
            self.onChange()
            self.onOrganized()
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
