import Foundation
import Observation
#if os(iOS)
import UIKit
#endif
import WidgetKit

/// Which vault is open, and what is on screen while none is: the first-run
/// choice, a wait for iCloud, or the open vault with its store. Switching,
/// creating, opening from GitHub and deleting all end here, by building a new
/// store: every screen under the app is rebuilt from it (`generation`), so no
/// note, query or path of the old vault survives a switch.
@MainActor
@Observable
final class VaultSession {
    enum Phase: Equatable {
        /// Waiting for the iCloud container: the first call can take long.
        case resolving
        /// Nothing chosen yet: the first-run screen.
        case onboarding
        /// The vault is in iCloud and iCloud is not there (signed out, Drive off).
        case unavailable(String)
        case ready
    }

    /// What each storage offers right now, for onboarding and the switcher.
    struct Storage: Equatable {
        /// The container's `Documents/`; nil when iCloud Drive is not usable.
        var documents: URL?
        var icloud: [VaultEntry] = []
        var device: [VaultEntry] = []
        /// Folders opened from Files.
        var picked: [VaultEntry] = []
        /// True until the iCloud container answered once: "no iCloud" is only
        /// honest after that.
        var resolving = true
    }

    private(set) var phase: Phase = .resolving
    private(set) var store: VaultStore
    private(set) var cloud: KoreCloudSync
    /// GitHub sync, idle until a repository is connected.
    private(set) var github: GitHubSync
    private(set) var entry: VaultEntry?
    /// Bumped each time a different vault opens.
    private(set) var generation = 0
    private(set) var storage = Storage()
    /// Keeps an iCloud vault fresh while the app is open; nil for other storage.
    private(set) var icloud: ICloudRefresh?
    /// A vault opened from Files that Kore could not reach at launch: the
    /// first-run screen asks for the folder again.
    var lostFolder: VaultEntry?
    /// The vaults are on their way to the shared storage (`VaultMove`).
    private(set) var movingVaults = false
    private static let failedMoves = "vaults.failedMoves"
    private static let movingFrom = "vaults.movingFrom"

    init() {
        let blank = Self.blankStore()
        store = blank
        cloud = KoreCloudSync(store: blank)
        github = GitHubSync(store: blank)
        #if os(iOS)
        BackgroundSync.session = self
        #endif
        VaultLibrary.adoptOldSettings()
        if let launch = VaultLibrary.launchOverride, let root = VaultLibrary.root(of: launch, documents: nil) {
            activate(Self.demoKoreCloud(launch), root: root)
        } else if case let folders = VaultMove.pending(), !folders.isEmpty, UserDefaults.standard.integer(forKey: Self.failedMoves) < 3 {
            movingVaults = true
            // Kept until the move is over: cut short, the next launch would
            // read the path written just below.
            let defaults = UserDefaults.standard, last = defaults.string(forKey: Self.movingFrom) ?? Vault.shared?.string(forKey: VaultLibrary.pathKey)
            defaults.set(last, forKey: Self.movingFrom)
            // For Siri, should the move have to wait: an update changes the path.
            if let saved = VaultLibrary.active, saved.storage == .device, let root = VaultLibrary.root(of: saved, documents: nil) {
                VaultLibrary.remember(root)
            }
            Task { await move(folders, last: last) }
        } else {
            openLast()
        }
    }

    /// Moves the vaults out of Documents, then opens the last one. One that
    /// cannot move opens from where it is; the next launches try again, three
    /// failed ones in all.
    private func move(_ folders: [String], last: String?) async {
        #if os(iOS)
        // A launch in the background can find the iPhone locked, and the Kore
        // Cloud pairing out of reach with it.
        while !UIApplication.shared.isProtectedDataAvailable { try? await Task.sleep(for: .seconds(1)) }
        #endif
        VaultLibrary.moving = true
        let records = VaultMove.Records(cloud: CloudAccess.saved, github: GitHubLink.saved, last: last)
        let moved = await Task.detached(priority: .userInitiated) {
            folders.filter { folder in
                do {
                    try VaultMove.run(folder, records: records.places)
                    VaultIndex.forget(VaultLibrary.documents.appendingPathComponent(folder, isDirectory: true))
                    print("[kore-native] vault_moved \(folder)")
                    return true
                } catch {
                    print("[kore-native] vault not moved, opened where it is: \(error.localizedDescription)")
                    return false
                }
            }
        }.value
        movingVaults = false
        openLast()
        VaultLibrary.moving = false
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Self.movingFrom)
        if moved.count == folders.count {
            IntentInbox.shared.notice = "The share sheet and widgets can now use your notes. A backup is in Files."
        } else {
            defaults.set(defaults.integer(forKey: Self.failedMoves) + 1, forKey: Self.failedMoves)
            IntentInbox.shared.notice = "Your notes are safe where they were, but the share sheet and widgets can\u{2019}t use them yet."
        }
    }

    private func openLast() {
        if let saved = VaultLibrary.active {
            if saved.storage == .icloud {
                Task { await openSaved(saved) }
            } else if let root = VaultLibrary.root(of: saved, documents: nil), FileManager.default.fileExists(atPath: root.path) {
                activate(saved, root: root)
            } else {
                // A folder from Files that moved out of reach: say so, and offer it again.
                if saved.storage == .picked { lostFolder = saved }
                chooseVault()
            }
        } else if let first = VaultLibrary.deviceVaults().first, let root = VaultLibrary.root(of: first, documents: nil) {
            // A vault made by an earlier build: nobody has to choose again.
            activate(first, root: root)
        } else {
            chooseVault()
        }
    }

    /// Harness only, `-KoreDemoKoreCloud icloud|device`: a Kore Cloud that
    /// never answers (cloud.invalid) paired with the harness's folder; with
    /// `icloud` the folder stands in for an iCloud vault, to show the move.
    private static func demoKoreCloud(_ launch: VaultEntry) -> VaultEntry {
        guard let demo = UserDefaults.standard.string(forKey: "KoreDemoKoreCloud") else { return launch }
        CloudAccess.saved = CloudAccess(url: "https://cloud.invalid", key: "demo", deviceId: "demo", deviceName: "iPhone")
        let entry = demo == "icloud" ? VaultEntry(storage: .icloud, folder: launch.name) : launch
        KoreCloudSync.pair(vaultID: entry.id)
        return entry
    }

    /// A store with no vault behind it, for the moments none is open.
    private static func blankStore() -> VaultStore {
        VaultStore(vault: Vault(root: URL(fileURLWithPath: "/nonexistent-kore-vault", isDirectory: true)), id: "")
    }

    // MARK: Opening

    /// Opens `entry` from `root`: a new store, a new Kore Cloud, every screen rebuilt.
    private func activate(_ entry: VaultEntry, root: URL) {
        icloud?.stop()
        cloud.suspend()
        github.suspend()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // The harness's folder is for this launch only.
        if entry.storage != .folder, VaultLibrary.launchOverride == nil { VaultLibrary.active = entry }
        VaultLibrary.remember(root)
        let next = VaultStore(vault: Vault(root: root), id: entry.id)
        store = next
        cloud = KoreCloudSync(store: next)
        github = GitHubSync(store: next)
        self.entry = entry
        icloud = entry.storage == .icloud ? ICloudRefresh(store: next, root: root) : nil
        generation += 1
        phase = .ready
        WidgetCenter.shared.reloadAllTimelines()
        print("[kore-native] vault_open \(entry.id)")
        #if os(iOS)
        PerfBench.stamp("vault_ready")
        #endif
    }

    /// The vault remembered from the last launch, which lives in iCloud: wait
    /// for the container, off the main thread.
    private func openSaved(_ saved: VaultEntry) async {
        phase = .resolving
        let documents = await Task.detached(priority: .userInitiated) { ICloudContainer.documentsRoot() }.value
        storage.documents = documents
        guard let documents else {
            phase = .unavailable("Your notes are stored in iCloud Drive, but iCloud isn’t available on this device. Sign in to iCloud in Settings, then try again.")
            return
        }
        var chosen = saved
        // Renamed on another device: open another vault instead of an empty one.
        if !FileManager.default.fileExists(atPath: documents.appendingPathComponent(saved.folder).path),
           let other = VaultLibrary.icloudVaults(in: documents).first {
            chosen = other
        }
        guard let root = VaultLibrary.root(of: chosen, documents: documents) else { return }
        activate(chosen, root: root)
    }

    /// Back to the first-run screen: nothing is open.
    private func chooseVault() {
        phase = .onboarding
        Task { await refreshStorage() }
    }

    /// Reads what iCloud Drive and this device hold. The container is asked
    /// every time: a path is never kept, and another device may have added
    /// a vault since the last look.
    func refreshStorage() async {
        storage.device = VaultLibrary.deviceVaults()
        let documents = await Task.detached(priority: .userInitiated) { ICloudContainer.documentsRoot() }.value
        let found = await Task.detached(priority: .userInitiated) { documents.map(VaultLibrary.icloudVaults(in:)) ?? [] }.value
        storage = Storage(documents: documents, icloud: found, device: VaultLibrary.deviceVaults(), picked: PickedFolders.all(), resolving: false)
    }

    /// The unavailable screen's Try again.
    func retry() {
        guard let saved = VaultLibrary.active else { return chooseVault() }
        Task { await openSaved(saved) }
    }

    func chooseAnother() { chooseVault() }

    // MARK: Switching and creating

    func switchTo(_ target: VaultEntry) async throws {
        guard target.id != entry?.id else { return }
        if target.storage == .icloud, KoreCloudSync.isOn { throw VaultLibraryError.icloudWithKoreCloud }
        if target.storage == .picked {
            let root = try PickedFolders.open(target)
            if KoreCloudSync.isOn, PickedFolders.isICloud(root) { throw VaultLibraryError.icloudWithKoreCloud }
            return activate(target, root: root)
        }
        let documents = try await documents(for: target.storage)
        guard let root = VaultLibrary.root(of: target, documents: documents) else { throw VaultLibraryError.icloudUnavailable }
        activate(target, root: root)
    }

    /// Opens a folder picked in Files as a vault, as it is: nothing is copied
    /// or seeded, and it keeps its own sync record from scratch, so a first
    /// sync only pulls and merges. A folder iCloud Drive keeps is refused
    /// while Kore Cloud is on.
    func openFolder(_ url: URL) async throws {
        if KoreCloudSync.isOn, PickedFolders.isICloud(url) { throw VaultLibraryError.icloudWithKoreCloud }
        let entry = try PickedFolders.add(url)
        if let lost = lostFolder, lost.id != entry.id { PickedFolders.forget(lost) }
        lostFolder = nil
        let root = try PickedFolders.open(entry)
        activate(entry, root: root)
    }

    /// True when the open vault is kept by iCloud Drive, as an iCloud vault
    /// or a folder from Files inside it.
    var openIsICloud: Bool {
        entry?.storage == .icloud || entry?.storage == .picked && PickedFolders.isICloud(store.vault.root)
    }

    /// A new, empty vault with the starter notes, opened at once.
    /// With Kore Cloud on, it starts empty instead: Kore Cloud fills it, and
    /// starter notes would be pushed into the user's real vault.
    func create(name: String, storage kind: VaultEntry.Storage) async throws {
        let cloudOn = KoreCloudSync.isOn
        if kind == .icloud, cloudOn { throw VaultLibraryError.icloudWithKoreCloud }
        let documents = try await documents(for: kind)
        await refreshStorage()
        let existing = kind == .icloud ? storage.icloud : storage.device
        let (created, root) = try VaultLibrary.create(name: name, storage: kind, documents: documents, existing: existing, seed: !cloudOn)
        activate(created, root: root)
    }

    // MARK: Kore Cloud keeps its vault on this iPhone

    /// Joins Kore Cloud from a pairing link. From an iCloud vault it joins
    /// with a new, empty vault on this iPhone instead, and opens it for Kore
    /// Cloud to fill; the iCloud folder is left as it is.
    func connectCloud(link: String) async throws {
        guard openIsICloud else { return try await cloud.connect(link: link) }
        let (created, root) = try newCloudVault()
        do {
            try await KoreCloudSync.claim(link: link)
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw error
        }
        KoreCloudSync.pair(vaultID: created.id)
        activate(created, root: root)
    }

    /// An install that paired Kore Cloud with an iCloud vault: Kore Cloud
    /// moves to a new vault on this iPhone, which it fills from scratch. The
    /// iCloud folder and its notes stay where they are.
    func moveCloudToDevice() throws {
        let (created, root) = try newCloudVault()
        KoreCloudSync.pair(vaultID: created.id)
        activate(created, root: root)
    }

    /// An empty vault on this iPhone named after the open one ("Notes",
    /// "Notes 2"…): no starter notes, so the first sync pushes nothing.
    private func newCloudVault() throws -> (VaultEntry, URL) {
        let device = VaultLibrary.deviceVaults()
        let name = VaultLibrary.freeName(entry?.name ?? "Notes", in: device)
        return try VaultLibrary.create(name: name, storage: .device, documents: nil, existing: device, seed: false)
    }

    /// Moves the open vault's folder to the trash and returns to the choice.
    func deleteOpenVault() async throws {
        guard let entry else { return }
        let documents = try await documents(for: entry.storage)
        guard let root = VaultLibrary.root(of: entry, documents: documents) else { return }
        icloud?.stop()
        cloud.suspend()
        github.suspend()
        // Its sync records go too: a new vault of the same name would open
        // empty with them, and every note would read as deleted.
        let records = [CloudAccess.saved.map { CloudSyncState.folder(for: $0, vault: root) },
                       GitHubLink.saved.map { GitHubSyncState.folder(for: $0, vault: root) }].compactMap { $0 }
        try await Task.detached(priority: .userInitiated) {
            try VaultLibrary.trash(root)
            for record in records { try? FileManager.default.removeItem(at: record) }
        }.value
        if entry.storage != .folder { VaultLibrary.active = nil }
        self.entry = nil
        store = Self.blankStore()
        cloud = KoreCloudSync(store: store)
        github = GitHubSync(store: store)
        icloud = nil
        generation += 1
        WidgetCenter.shared.reloadAllTimelines()
        chooseVault()
    }

    /// Downloads a GitHub repository into a new vault on this device and opens it.
    func openFromGitHub(_ repo: GitHubRepo, token: String, allowPublic: Bool) async throws {
        storage.device = VaultLibrary.deviceVaults()
        let name = VaultLibrary.freeName(VaultLibrary.clean(repo.name) ?? "GitHub vault", in: storage.device)
        let (created, root) = try VaultLibrary.create(name: name, storage: .device, documents: nil, existing: storage.device, seed: false)
        do {
            try await GitHubVault.download(repo, token: token, allowPublic: allowPublic, into: root)
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw error
        }
        activate(created, root: root)
    }

    private func documents(for kind: VaultEntry.Storage) async throws -> URL? {
        guard kind == .icloud else { return nil }
        if let known = storage.documents { return known }
        guard let documents = await Task.detached(priority: .userInitiated, operation: { ICloudContainer.documentsRoot() }).value else {
            throw VaultLibraryError.icloudUnavailable
        }
        storage.documents = documents
        return documents
    }

    // MARK: Scene

    func sceneActive() { icloud?.resume() }
    func sceneBackground() {
        icloud?.stop()
        #if os(iOS)
        BackgroundSync.schedule()
        #endif
    }
}
