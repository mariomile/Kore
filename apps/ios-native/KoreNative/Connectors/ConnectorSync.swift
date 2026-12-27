import Foundation
import Observation

/// What a connector's last run left to show: the line under its Sync switch.
enum ConnectorOutcome: Equatable {
    case synced(created: Int, updated: Int)
    case failed(String)
}

/// Runs the connectors for the open vault (the Mac's connector runner): one
/// run at a time per source, on a schedule while Kore is in front, and on
/// demand. Notes land as plain files in the vault; the list reloads after.
@MainActor
@Observable
final class ConnectorSync {
    static let shared = ConnectorSync()

    private(set) var settings: [ConnectorID: ConnectorSettings] = [:]
    private(set) var connected: Set<ConnectorID> = []
    private(set) var running: Set<ConnectorID> = []
    private(set) var outcome: [ConnectorID: ConnectorOutcome] = [:]

    @ObservationIgnored private weak var store: VaultStore?
    @ObservationIgnored private var sessionStart = Date()
    @ObservationIgnored private var tick: Task<Void, Never>?
    @ObservationIgnored private let generations = Generations()
    /// True while another app writes these sources into the same vault (the
    /// Kore app on a Mac): automatic passes wait, so nothing lands twice.
    @ObservationIgnored var holds: () -> Bool = { false }

    /// Ties the runner to the open vault and starts its clock.
    func attach(_ store: VaultStore) {
        self.store = store
        ConnectorSettingsStore.forgetDeviceReadwise()
        reload()
        sessionStart = Date()
        tick?.cancel()
        tick = Task { [weak self] in
            while !Task.isCancelled {
                await self?.retireWhatKoreCloudHolds()
                // Another vault was attached while Kore Cloud answered.
                guard !Task.isCancelled else { return }
                self?.pass()
                try? await Task.sleep(nanoseconds: 5 * 60 * 1_000_000_000)
            }
        }
    }

    private var root: URL? { store?.vault.root }

    func reload() {
        guard let root else { return }
        for def in ConnectorDef.all {
            settings[def.id] = ConnectorSettingsStore.load(def.id, root: root)
            if ConnectorSettingsStore.token(def.id) != nil { connected.insert(def.id) } else { connected.remove(def.id) }
        }
    }

    func current(_ id: ConnectorID) -> ConnectorSettings { settings[id] ?? ConnectorSettings() }

    /// Changes a connector's settings and writes them to the device and the vault.
    func update(_ id: ConnectorID, _ change: (inout ConnectorSettings) -> Void) {
        var next = current(id)
        change(&next)
        guard next != current(id) else { return }
        settings[id] = next
        guard let root else { return }
        do { try ConnectorSettingsStore.save(id, next, root: root) } catch { outcome[id] = .failed(error.localizedDescription) }
    }

    // MARK: Connect and disconnect

    /// Checks `token` with the source, keeps it in the Keychain and turns the
    /// connector on. `importPast` off starts the window now, so what already
    /// sits in the vault from another app is not imported twice.
    func connect(_ id: ConnectorID, token: String, importPast: Bool) async throws {
        let def = ConnectorDef.of(id)
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ConnectorError(kind: .auth, message: "Paste your \(def.tokenNoun) first") }
        try await def.verify(trimmed, Self.transport)
        guard ConnectorSettingsStore.setToken(trimmed, id) else {
            throw ConnectorError(kind: .io, message: "Kore couldn’t keep the \(def.tokenNoun) in this iPhone’s Keychain")
        }
        connected.insert(id)
        outcome[id] = nil
        update(id) {
            $0.enabled = true
            $0.lastSyncedAt = nil
            $0.importFrom = importPast ? nil : Date()
        }
        syncNow(id)
    }

    /// Forgets the credential and stops syncing. Notes already in the vault stay.
    func disconnect(_ id: ConnectorID) {
        generations.bump(id)
        ConnectorSettingsStore.setToken(nil, id)
        connected.remove(id)
        running.remove(id)
        outcome[id] = nil
        update(id) {
            $0.enabled = false
            $0.lastSyncedAt = nil
            $0.importFrom = nil
        }
    }

    /// Before every automatic pass: a source another device moved to Kore
    /// Cloud stops here too. Asked only while this device still runs Granola;
    /// when Kore Cloud can't say, the device goes on.
    private func retireWhatKoreCloudHolds() async {
        guard connected.contains(.granola), await GranolaCloud.held(CloudAccess.saved) == true else { return }
        retire(.granola)
    }

    /// Kore Cloud writes this source's notes now: this device forgets its
    /// key and stops, so nothing lands twice. Its notes and settings stay.
    func retire(_ id: ConnectorID) {
        guard connected.contains(id) else { return }
        disconnect(id)
    }

    // MARK: Runs

    /// An automatic pass: every connected, enabled source that is due.
    func pass() {
        guard !holds() else { return }
        // A credential the Keychain refused at launch (iOS started Kore with
        // the iPhone locked) is read again.
        for def in ConnectorDef.all where !connected.contains(def.id) && ConnectorSettingsStore.token(def.id) != nil {
            connected.insert(def.id)
        }
        let now = Date()
        for def in ConnectorDef.all where connected.contains(def.id) && current(def.id).enabled {
            if ConnectorSettingsStore.isDue(current(def.id), now: now, sessionStart: sessionStart) { syncNow(def.id) }
        }
    }

    /// Syncs one source now; a run already going is left alone.
    func syncNow(_ id: ConnectorID) {
        guard let store, !running.contains(id), let token = ConnectorSettingsStore.token(id) else { return }
        let def = ConnectorDef.of(id)
        let s = current(id)
        let root = store.vault.root
        let daily = store.daily
        let generation = generations.value(id)
        let stale = generations
        running.insert(id)
        let input = SyncInput(
            def: def, token: token, folder: s.folder ?? def.defaultFolder, pattern: s.pattern, tags: s.tags,
            options: s.options, dailyHeading: s.dailyLink ? (s.dailyHeading ?? def.dailyHeading) : nil,
            since: s.lastSyncedAt, floor: s.importFrom, root: root,
            dailyPath: { day in daily.path(for: Self.date(day)) },
            fetch: Self.transport, isStale: { stale.value(id) != generation })
        Task {
            let result: Result<SyncResult, Error> = await Task.detached(priority: .utility) {
                do { return .success(try await ConnectorEngine.sync(input)) } catch { return .failure(error) }
            }.value
            guard generations.value(id) == generation else { return }
            running.remove(id)
            switch result {
            case let .success(done):
                outcome[id] = .synced(created: done.created, updated: done.updated)
                if let at = done.syncedAt { update(id) { $0.lastSyncedAt = at } }
                if done.created + done.updated > 0 {
                    await store.load()
                    store.onLocalChange?(nil)
                }
            case let .failure(error):
                outcome[id] = .failed(error.localizedDescription)
            }
        }
    }

    private nonisolated static func date(_ day: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: day) ?? Date()
    }

    // MARK: Transport

    /// The network, or in a debug build started with `-KoreConnectorFixtures
    /// <folder>`, recorded replies from that folder.
    static let transport: HTTPFetch = {
        #if DEBUG
        if let folder = UserDefaults.standard.string(forKey: "KoreConnectorFixtures"), !folder.isEmpty {
            return FixtureTransport.make(folder: URL(fileURLWithPath: folder, isDirectory: true))
        }
        #endif
        return HTTP.live
    }()
}

/// A per-connector run counter: a disconnect bumps it, which turns a run still
/// going into a stale one that writes nothing more and records nothing.
final class Generations: @unchecked Sendable {
    private var counts: [ConnectorID: Int] = [:]
    private let lock = NSLock()

    func value(_ id: ConnectorID) -> Int {
        lock.lock(); defer { lock.unlock() }
        return counts[id, default: 0]
    }

    func bump(_ id: ConnectorID) {
        lock.lock(); defer { lock.unlock() }
        counts[id, default: 0] += 1
    }
}
