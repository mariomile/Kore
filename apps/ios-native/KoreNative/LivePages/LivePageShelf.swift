import Foundation
import Observation

/// A live page as a list shows it, from its mark.
struct LivePageEntry: Hashable, Identifiable, Sendable {
    let path: String
    let name: String
    let symbol: String

    var id: String { path }

    init(path: String, _ manifest: LivePageManifest) {
        self.path = path
        name = manifest.name
        symbol = manifest.icon.map { "Sym-" + $0 } ?? Self.standard
    }

    /// By its file alone, until that is read or once it is no page any more.
    init(unread path: String) {
        self.path = path
        name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        symbol = Self.standard
    }

    static let standard = "Layers"

    /// Read from the head of the file at `path`; nil when it is no live page.
    init?(path: String, in root: URL) {
        guard case .live(let manifest)? = LivePageFile(headOf: root.appendingPathComponent(path)) else { return nil }
        self.init(path: path, manifest)
    }
}

/// The names of the vault's live pages, for its tabs, pins and search.
/// Nothing is read until one is asked for: a page costs nothing while closed.
@MainActor @Observable final class LivePageShelf {
    private(set) var entries: [String: LivePageEntry] = [:]
    private let root: URL
    private let vaultID: String
    /// The files read, or being read: a sealed page is not read again.
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private var isListed = false
    /// Every page of the vault is in `entries`.
    private(set) var isRead = false
    @ObservationIgnored private var listening: NSObjectProtocol?

    init(root: URL, vault: String) {
        self.root = root
        vaultID = vault
        listening = NotificationCenter.default.addObserver(forName: .koreFilesChangedOnDisk, object: nil, queue: .main) { [weak self] note in
            let paths = note.object as? [String] ?? []
            MainActor.assumeIsolated {
                guard let self else { return }
                self.read(paths.filter { LivePageDocument.isWeb($0) && (self.isListed || self.asked.contains($0)) })
            }
        }
    }

    deinit { if let listening { NotificationCenter.default.removeObserver(listening) } }

    /// The live page at `path`, once its file has been read.
    func entry(_ path: String) -> LivePageEntry? {
        if LivePageDocument.isWeb(path), !asked.contains(path) { read([path]) }
        return entries[path]
    }

    /// The page at `path` for a row that stands there whatever its file says: a pin.
    func pinned(_ path: String) -> LivePageEntry { entry(path) ?? LivePageEntry(unread: path) }

    /// All of them, by name. Whoever shows them asks for the `list` first.
    var all: [LivePageEntry] {
        entries.values.sorted { left, right in
            let order = left.name.localizedStandardCompare(right.name)
            return order == .orderedSame ? left.path < right.path : order == .orderedAscending
        }
    }

    /// Those whose name holds every word of `query`, by name.
    func named(_ query: String) -> [LivePageEntry] {
        let words = query.split(separator: " ")
        guard !words.isEmpty else { return [] }
        list()
        return all.filter { page in words.allSatisfy { page.name.localizedStandardContains($0) } }
    }

    /// Why the page at `path` can't go by `name`; nil when it can. Two pages of
    /// one name could not be told apart in a list or in search.
    func problem(_ name: String, for path: String) -> String? {
        let wanted = TextRules.fold(name)
        if wanted.isEmpty { return "Enter a name." }
        return entries.values.contains { $0.path != path && TextRules.fold($0.name) == wanted } ? "There’s already a live page with this name." : nil
    }

    /// Finds every live page of the vault, once: a search is about to need them,
    /// or already does.
    func list() {
        guard !isListed else { return }
        isListed = true
        let vault = Vault(root: root)
        Task {
            let paths = await Task.detached(priority: .userInitiated) { [vaultID] in
                let files = vault.files(), pages = files.filter { $0.kind == .web }.map(\.path)
                // A vault that answers nothing may only be out of reach.
                if !files.isEmpty { LivePageMemory.prune(vault: vaultID, keeping: pages) }
                return pages
            }.value
            // Those asked for on their own meanwhile are read here too: the
            // list is whole only with them.
            await take(paths)
            isRead = true
        }
    }

    private func read(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        Task { await take(paths) }
    }

    private func take(_ paths: [String]) async {
        asked.formUnion(paths)
        let root = root
        let found = await Task.detached(priority: .userInitiated) { paths.map { LivePageEntry(path: $0, in: root) } }.value
        for (path, entry) in zip(paths, found) where entries[path] != entry { entries[path] = entry }
    }
}
