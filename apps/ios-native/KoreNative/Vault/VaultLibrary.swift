import Foundation

/// One vault Kore can open: where it lives and what it is called. Only the
/// choice is remembered, never an absolute path: container paths change
/// across a restore or an update, so each launch derives the path again
/// (Tauri's `useMobileGraphBoot`).
struct VaultEntry: Codable, Hashable, Identifiable, Sendable {
    enum Storage: String, Codable, Sendable {
        /// A folder in the app's iCloud Drive container.
        case icloud
        /// A folder in this app's own storage, never synced.
        case device
        /// A folder at a given path: the harness's `-KoreVaultPath`.
        case folder
    }

    let storage: Storage
    /// icloud: the folder's name in the container's `Documents/`. device: the
    /// path under the app's local base. folder: an absolute path.
    let folder: String

    var id: String { "\(storage.rawValue):\(folder)" }
    var name: String { (folder as NSString).lastPathComponent }

    var storageLabel: String {
        switch storage {
        case .icloud: "iCloud Drive"
        case .device, .folder: "This device"
        }
    }
}

/// The vaults on this iPhone and the one that is open. Nothing is listed in
/// a database: iCloud vaults are the folders in the container and device
/// vaults the folders under `Vaults/`, so the list can never disagree with
/// the disk, and another device can add an iCloud vault at any time.
enum VaultLibrary {
    private static let activeKey = "vaults.active"
    /// The path the widgets, the share sheet and Shortcuts open: written by
    /// the app each time a vault opens.
    static let pathKey = "KoreVaultPath"

    /// Where earlier builds kept the only vault.
    static let firstDeviceFolder = "Vault"
    private static let deviceFolders = "Vaults"

    // MARK: Remembered choice

    static var active: VaultEntry? {
        get { Vault.shared?.data(forKey: activeKey).flatMap { try? JSONDecoder().decode(VaultEntry.self, from: $0) } }
        set { Vault.shared?.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: activeKey) }
    }

    /// `-KoreVaultPath /some/folder`: a launch argument, so the harness can
    /// point the app at a synthetic vault. It skips onboarding.
    static var launchOverride: VaultEntry? {
        UserDefaults.standard.string(forKey: pathKey).flatMap { $0.isEmpty ? nil : VaultEntry(storage: .folder, folder: $0) }
    }

    static func remember(_ root: URL) {
        Vault.shared?.set(root.path, forKey: pathKey)
    }

    // MARK: Where things live

    /// The app's own storage: the App Group container the widgets share, or
    /// the app's Documents where there is none.
    static var localBase: URL {
        let fm = FileManager.default
        return fm.containerURL(forSecurityApplicationGroupIdentifier: Vault.appGroup)
            ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Where earlier builds kept the vault before the App Group existed.
    private static var oldDocumentsVault: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(firstDeviceFolder, isDirectory: true)
    }

    /// The folder of a vault; nil for iCloud while the container is unknown.
    static func root(of entry: VaultEntry, documents: URL?) -> URL? {
        switch entry.storage {
        case .icloud: documents?.appendingPathComponent(entry.folder, isDirectory: true)
        case .device: localBase.appendingPathComponent(entry.folder, isDirectory: true)
        case .folder: URL(fileURLWithPath: entry.folder, isDirectory: true)
        }
    }

    /// Vaults on this device, by name. The first is where earlier builds kept
    /// the only vault.
    static func deviceVaults() -> [VaultEntry] {
        let fm = FileManager.default
        var found: [VaultEntry] = []
        if fm.fileExists(atPath: localBase.appendingPathComponent(firstDeviceFolder).path) {
            found.append(VaultEntry(storage: .device, folder: firstDeviceFolder))
        }
        let extra = (try? fm.contentsOfDirectory(at: localBase.appendingPathComponent(deviceFolders), includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        found += extra
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            .map { VaultEntry(storage: .device, folder: "\(deviceFolders)/\($0.lastPathComponent)") }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return found
    }

    static func icloudVaults(in documents: URL) -> [VaultEntry] {
        ICloudContainer.vaultFolders(in: documents).map { VaultEntry(storage: .icloud, folder: $0) }
    }

    /// Earlier builds kept the vault in the app's Documents: the App Group
    /// folder takes it over, before anything else looks at either.
    static func adoptOldDocumentsVault() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: oldDocumentsVault.path), fm.containerURL(forSecurityApplicationGroupIdentifier: Vault.appGroup) != nil else { return }
        let target = Vault(root: localBase.appendingPathComponent(firstDeviceFolder, isDirectory: true))
        _ = target.moveIn(from: oldDocumentsVault)
    }

    // MARK: New vaults

    /// A folder name safe to create: no separators, no leading dot, trimmed
    /// (Tauri's `cleanGraphName`). Nil when nothing usable is left.
    static func clean(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("."), trimmed.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:")) == nil else { return nil }
        return trimmed
    }

    /// Names collide whatever the case: the iPhone's file system does not tell
    /// "notes" from "Notes".
    static func isTaken(_ name: String, in vaults: [VaultEntry]) -> Bool {
        vaults.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// A vault with a name that is free: "Kore", then "Kore 2", "Kore 3"…
    static func freeName(_ base: String, in vaults: [VaultEntry]) -> String {
        var name = base, n = 2
        while isTaken(name, in: vaults) {
            name = "\(base) \(n)"
            n += 1
        }
        return name
    }

    /// Creates the folder for a new vault and gives it the starter notes.
    /// `existing` is every vault of that storage, for the name check.
    static func create(name: String, storage: VaultEntry.Storage, documents: URL?, existing: [VaultEntry], seed: Bool = true) throws -> (VaultEntry, URL) {
        guard let clean = clean(name) else { throw VaultLibraryError.badName }
        guard !isTaken(clean, in: existing) else { throw VaultLibraryError.nameTaken(clean) }
        let entry: VaultEntry
        switch storage {
        case .icloud:
            guard documents != nil else { throw VaultLibraryError.icloudUnavailable }
            entry = VaultEntry(storage: .icloud, folder: clean)
        case .device:
            entry = VaultEntry(storage: .device, folder: "\(deviceFolders)/\(clean)")
        case .folder:
            throw VaultLibraryError.badName
        }
        guard let root = root(of: entry, documents: documents) else { throw VaultLibraryError.icloudUnavailable }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if seed { Vault(root: root).seedIfEmpty() }
        return (entry, root)
    }

    /// Moves the vault's folder to the trash (Tauri's Delete vault). In iCloud
    /// that reaches every device, where it waits in Recently Deleted.
    static func trash(_ root: URL) throws {
        do {
            try FileManager.default.trashItem(at: root, resultingItemURL: nil)
        } catch {
            try FileManager.default.removeItem(at: root)
        }
    }
}

enum VaultLibraryError: LocalizedError {
    case badName
    case nameTaken(String)
    case icloudUnavailable
    case icloudWithKoreCloud

    var errorDescription: String? {
        switch self {
        case .badName: "Use a name without slashes or a leading dot."
        case .nameTaken(let name): "A vault named \(name) already exists here."
        case .icloudUnavailable: "iCloud Drive isn’t available on this device."
        case .icloudWithKoreCloud: "Kore Cloud is on, so your notes stay on this iPhone. Disconnect Kore Cloud in Settings, Sync to use iCloud Drive."
        }
    }
}
