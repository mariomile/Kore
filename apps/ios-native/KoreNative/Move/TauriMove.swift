import Foundation
import Observation
import os

/// Brings everything the old iPhone app (Tauri) left for this one into it:
/// the vault that lived on this iPhone, its Kore Cloud, chats, settings and
/// keys. Every step can run again, so a move cut short is finished by
/// starting it over; the old app hears that it is done only at the very end.
@MainActor
@Observable
final class TauriMove: Identifiable {
    enum Line: CaseIterable { case cloud, files, chats, settings, keys }

    enum Phase: Equatable {
        case offered, running, done
        case failed(String)
    }

    private(set) var phase = Phase.offered
    /// The lines already in, in the order they run.
    private(set) var finished: Set<Line> = []
    /// Providers and sources whose key the old app had lost already.
    private(set) var withoutKey: [String] = []
    let handoff: TauriHandoff
    /// The keys as the offer found them, for its counts alone.
    private let offeredKeys: [String: String]
    private let readKeys: () throws -> [String: String]
    private let defaults: UserDefaults

    init(_ handoff: TauriHandoff, defaults: UserDefaults = .standard, keys: @escaping () throws -> [String: String] = TauriKeychain.secrets) {
        self.handoff = handoff
        self.defaults = defaults
        readKeys = keys
        offeredKeys = (try? keys()) ?? [:]
    }

    /// The vault that lived on this iPhone.
    private var ownVault: TauriHandoff.Manifest.HandedVault? { handoff.manifest.vaults.first }

    /// What the offer lists, with a count or a name where there is one.
    var lines: [(line: Line, value: String)] {
        let vaults = handoff.manifest.vaults
        let values: [Line: String] = [
            .cloud: TauriSecrets.cloud(in: offeredKeys) == nil ? "" : ownVault?.name ?? "",
            .files: count(vaults.reduce(0) { $0 + $1.files }),
            .chats: count(vaults.reduce(0) { $0 + $1.conversations }),
            .keys: count(TauriSecrets.count(offeredKeys)),
        ]
        return Line.allCases.compactMap { line in
            if line == .settings { return (line, "") }
            return values[line].flatMap { $0.isEmpty ? nil : (line, $0) }
        }
    }

    private func count(_ number: Int) -> String { number == 0 ? "" : number.formatted() }

    // MARK: Running

    func run(in session: VaultSession) async {
        guard phase != .running, phase != .done else { return }
        phase = .running
        finished = []
        do {
            try await bringAll(in: session)
            phase = .done
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func bringAll(in session: VaultSession) async throws {
        let handoff = handoff
        try await Task.detached(priority: .userInitiated) { try handoff.check() }.value
        let document = try handoff.settings()
        let keys: [String: String]
        do { keys = try readKeys() } catch { throw TauriMoveError.keysUnavailable }

        let home = try await bringVault(cloud: TauriSecrets.cloud(in: keys), in: session)
        finished.formUnion([.cloud, .files])

        try await Task.detached(priority: .userInitiated) { try Self.bringChats(handoff) }.value
        finished.insert(.chats)

        TauriPhoneSettings.apply(document, root: home?.root, defaults: defaults)
        finished.insert(.settings)

        try TauriSecrets.bring(keys)
        try TauriSecrets.shareProviderKeys(keys, document: document)
        withoutKey = TauriSecrets.absent(keys, document: document)
        finished.insert(.keys)

        if let home { try await open(home.entry, in: session) }
        TauriPhoneSettings.connectors(document)
        if session.phase == .ready { ConnectorSync.shared.attach(session.store) }
        try handoff.markImported()
        AppearanceSignal.shared.commit()
    }

    // MARK: The vault

    private static let vaultKey = "tauriMove.vault"

    /// The vault here that takes the old one's files, with them in it and
    /// Kore Cloud bound to it; nil when the old app had no vault of its own.
    private func bringVault(cloud: CloudAccess?, in session: VaultSession) async throws -> (entry: VaultEntry, root: URL)? {
        guard let old = ownVault, old.files > 0 || old.left > 0 || cloud != nil else { return nil }
        let here = CloudAccess.saved
        if let here, let cloud, here.url != cloud.url { throw TauriMoveError.otherCloud(here: here.host) }
        if old.left > 0, cloud == nil, here == nil { throw TauriMoveError.cloudMissing }
        // Notes left in Kore Cloud come back through it, so its vault takes the rest.
        let synced = cloud != nil || old.left > 0
        let home = try synced ? pairedVault(session) ?? newVault(old.name) : newVault(old.name)

        let source = handoff.folder(of: old), root = home.root
        try await Task.detached(priority: .userInitiated) { _ = try TauriFiles.bring(from: source, into: root) }.value

        if synced {
            // The vault is named before the key is filed: a pairing with no
            // vault would take whichever one opens next.
            KoreCloudSync.pair(vaultID: home.entry.id)
            if here == nil, let cloud {
                CloudAccess.saved = cloud
                guard CloudAccess.saved == cloud else { throw TauriMoveError.keyRefused }
            }
        }
        return home
    }

    /// The vault Kore Cloud already fills on this iPhone.
    private func pairedVault(_ session: VaultSession) -> (entry: VaultEntry, root: URL)? {
        guard KoreCloudSync.isOn,
              let entry = (VaultLibrary.deviceVaults() + PickedFolders.all()).first(where: { $0.id == KoreCloudSync.pairedVaultID }),
              let root = VaultLibrary.root(of: entry, documents: nil) else { return nil }
        return (entry, root)
    }

    /// An empty vault for the old one, remembered so that a second try goes
    /// on filling it.
    private func newVault(_ name: String) throws -> (entry: VaultEntry, root: URL) {
        let vaults = VaultLibrary.deviceVaults()
        if let id = defaults.string(forKey: Self.vaultKey), let entry = vaults.first(where: { $0.id == id }),
           let root = VaultLibrary.root(of: entry, documents: nil) { return (entry, root) }
        let free = VaultLibrary.freeName(VaultLibrary.clean(name) ?? "Notes", in: vaults)
        let (entry, root) = try VaultLibrary.create(name: free, storage: .device, documents: nil, existing: vaults, seed: false)
        defaults.set(entry.id, forKey: Self.vaultKey)
        return (entry, root)
    }

    private func open(_ entry: VaultEntry, in session: VaultSession) async throws {
        guard session.entry?.id == entry.id else { return try await session.switchTo(entry) }
        await session.store.load()
        session.cloud.localChanged(nil)
        session.github.localChanged()
    }

    // MARK: Chats

    /// Every chat ends as a file of the history, with its attachments: one
    /// that can't be stored whole stops the move.
    nonisolated static func bringChats(_ handoff: TauriHandoff) throws {
        let lost = OSAllocatedUnfairLock(initialState: false)
        func kept<Stored>(_ stored: Stored?) -> Stored? {
            if stored == nil { lost.withLock { $0 = true } }
            return stored
        }
        let sink = ChatFileSink(image: { kept(ChatFileSink.live.image($0, $1)) },
                                file: { kept(ChatFileSink.live.file($0, $1, $2)) })
        for vault in handoff.manifest.vaults where vault.conversations > 0 {
            guard let chats = TauriChats.read(root: handoff.folder(of: vault), sink: sink, skipping: ChatHistory.storedIDs()),
                  !lost.withLock({ $0 }) else { throw TauriMoveError.chatsUnreadable }
            for chat in chats { try ChatHistory.store(chat) }
        }
    }
}
