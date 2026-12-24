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
        /// A folder the user picked in Files (On My iPhone, a drive, a
        /// provider), reached through a security-scoped bookmark.
        case picked
    }

    let storage: Storage
    /// icloud: the folder's name in the container's `Documents/`. device: the
    /// path under the app's local base. folder: an absolute path. picked:
    /// `<bookmark id>/<folder name>`.
    let folder: String

    var id: String { "\(storage.rawValue):\(folder)" }
    var name: String { (folder as NSString).lastPathComponent }

    /// Where its notes are, after their number: "312 notes on this iPhone".
    var place: String {
        switch storage {
        case .icloud: "in iCloud Drive"
        case .device, .folder: "on this iPhone"
        case .picked: "in Files"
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

    /// TestFlight builds up to 0.3.28 were signed without the App Group, so
    /// their vaults are in the app's Documents. They stay there and open from
    /// there: the notes never move, and Files keeps showing them.
    private static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    /// Where a vault of this device is: Documents when it is there (a copy an
    /// older signed build left in the shared storage is the staler one), else
    /// the shared storage, where new ones go.
    static func deviceRoot(_ folder: String, base: URL = localBase, documents: URL = documents) -> URL {
        let old = documents.appendingPathComponent(folder, isDirectory: true)
        return FileManager.default.fileExists(atPath: old.path) ? old : base.appendingPathComponent(folder, isDirectory: true)
    }

    /// The folder of a vault; nil for iCloud while the container is unknown.
    static func root(of entry: VaultEntry, documents: URL?) -> URL? {
        switch entry.storage {
        case .icloud: documents?.appendingPathComponent(entry.folder, isDirectory: true)
        case .device: deviceRoot(entry.folder)
        case .folder: URL(fileURLWithPath: entry.folder, isDirectory: true)
        case .picked: try? PickedFolders.open(entry)
        }
    }

    /// Vaults on this device, by name. The first is where earlier builds kept
    /// the only vault.
    static func deviceVaults(base: URL = localBase, documents: URL = documents) -> [VaultEntry] {
        let fm = FileManager.default
        var found: [VaultEntry] = []
        if fm.fileExists(atPath: deviceRoot(firstDeviceFolder, base: base, documents: documents).path) {
            found.append(VaultEntry(storage: .device, folder: firstDeviceFolder))
        }
        let names = [base, documents].flatMap { home in
            ((try? fm.contentsOfDirectory(at: home.appendingPathComponent(deviceFolders), includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
                .map(\.lastPathComponent)
        }
        found += Set(names).map { VaultEntry(storage: .device, folder: "\(deviceFolders)/\($0)") }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return found
    }

    static func icloudVaults(in documents: URL) -> [VaultEntry] {
        ICloudContainer.vaultFolders(in: documents).map { VaultEntry(storage: .icloud, folder: $0) }
    }

    /// Those builds' shared settings, the open vault among them, are in the
    /// app's own preferences: copied to the App Group once, over what a signed
    /// build may have left there before them.
    static func adoptOldSettings() {
        let fm = FileManager.default, adopted = "settings.adopted"
        guard fm.containerURL(forSecurityApplicationGroupIdentifier: Vault.appGroup) != nil, let group = Vault.shared, !group.bool(forKey: adopted) else { return }
        let file = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Preferences/\(Vault.appGroup).plist")
        if fm.fileExists(atPath: file.path) {
            // Unreadable now: the next launch tries again.
            guard let old = NSDictionary(contentsOf: file) as? [String: Any] else { return }
            for (key, value) in old { group.set(value, forKey: key) }
        }
        group.set(true, forKey: adopted)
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
        case .folder, .picked:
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
        VaultIndex.forget(root)
    }
}

enum VaultLibraryError: LocalizedError {
    case badName
    case nameTaken(String)
    case icloudUnavailable
    case icloudWithKoreCloud
    case folderLost(String)
    case folderUnreadable

    var errorDescription: String? {
        switch self {
        case .badName: "Use a name without slashes or a leading dot."
        case .nameTaken(let name): "A vault named \(name) already exists here."
        case .icloudUnavailable: "iCloud Drive isn’t available on this device."
        case .icloudWithKoreCloud: "Kore Cloud is on, so your notes stay on this iPhone. Disconnect Kore Cloud in Settings, Sync to use iCloud Drive."
        case .folderLost(let name): "Kore can no longer reach the folder \(name). Open it again to keep using it."
        case .folderUnreadable: "Kore can't open that folder. Pick a folder you can write to."
        }
    }
}

/// Folders opened from Files: each kept as a security-scoped bookmark, so the
/// folder stays reachable across launches (and its move or rename), never as
/// a path. Access starts when a vault opens and lasts while the app runs.
enum PickedFolders {
    private static let key = "vaults.picked"
    /// Folders whose access is open, so each is started once.
    private static var open: Set<String> = []

    private static var bookmarks: [String: Data] {
        get { (UserDefaults.standard.dictionary(forKey: key) as? [String: Data]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// The vaults opened from Files, by name.
    static func all() -> [VaultEntry] {
        bookmarks.keys.compactMap { id -> VaultEntry? in
            guard let data = bookmarks[id] else { return nil }
            var stale = false
            let name = (try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale))?.lastPathComponent
            return VaultEntry(storage: .picked, folder: "\(id)/\(name ?? "Folder")")
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Keeps a folder the picker returned and answers its vault. The same
    /// folder picked twice is one vault.
    static func add(_ url: URL) throws -> VaultEntry {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.isWritableFile(atPath: url.path) else { throw VaultLibraryError.folderUnreadable }
        let data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        for entry in all() where (try? resolve(entry).path) == url.standardizedFileURL.path {
            bookmarks[id(of: entry)] = data
            return entry
        }
        let id = UUID().uuidString
        bookmarks[id] = data
        return VaultEntry(storage: .picked, folder: "\(id)/\(url.lastPathComponent)")
    }

    /// The folder of a picked vault, its access started. A bookmark iOS calls
    /// stale is saved again; one that no longer resolves throws `folderLost`.
    static func open(_ entry: VaultEntry) throws -> URL {
        let url = try resolve(entry)
        if !open.contains(url.path) {
            guard url.startAccessingSecurityScopedResource() else { throw VaultLibraryError.folderLost(entry.name) }
            open.insert(url.path)
        }
        return url
    }

    static func forget(_ entry: VaultEntry) {
        bookmarks[id(of: entry)] = nil
    }

    private static func id(of entry: VaultEntry) -> String {
        String(entry.folder.split(separator: "/").first ?? "")
    }

    private static func resolve(_ entry: VaultEntry) throws -> URL {
        guard let data = bookmarks[id(of: entry)] else { throw VaultLibraryError.folderLost(entry.name) }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale),
              FileManager.default.fileExists(atPath: url.path) || url.startAccessingSecurityScopedResource() else {
            throw VaultLibraryError.folderLost(entry.name)
        }
        if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            bookmarks[id(of: entry)] = fresh
        }
        return url
    }

    /// True for a folder iCloud Drive keeps (Mobile Documents, or any
    /// ubiquitous item): Kore Cloud never syncs one, as with iCloud vaults.
    static func isICloud(_ url: URL) -> Bool {
        url.path.contains("/Mobile Documents/") || FileManager.default.isUbiquitousItem(at: url)
    }
}
